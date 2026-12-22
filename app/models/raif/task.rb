# frozen_string_literal: true

# == Schema Information
#
# Table name: raif_tasks
#
#  id                     :bigint           not null, primary key
#  available_model_tools  :jsonb            not null
#  completed_at           :datetime
#  creator_type           :string
#  failed_at              :datetime
#  llm_model_key          :string           not null
#  prompt                 :text
#  prompt_studio_run      :boolean          default(FALSE), not null
#  raw_response           :text
#  redacted_at            :datetime
#  requested_language_key :string
#  response_format        :integer          default("text"), not null
#  run_with               :jsonb
#  source_type            :string
#  started_at             :datetime
#  system_prompt          :text
#  type                   :string           not null
#  created_at             :datetime         not null
#  updated_at             :datetime         not null
#  creator_id             :bigint
#  source_id              :bigint
#
# Indexes
#
#  index_raif_tasks_on_completed_at           (completed_at)
#  index_raif_tasks_on_created_at             (created_at)
#  index_raif_tasks_on_creator                (creator_type,creator_id)
#  index_raif_tasks_on_failed_at              (failed_at)
#  index_raif_tasks_on_source                 (source_type,source_id)
#  index_raif_tasks_on_started_at             (started_at)
#  index_raif_tasks_on_type                   (type)
#  index_raif_tasks_on_type_and_completed_at  (type,completed_at)
#  index_raif_tasks_on_type_and_failed_at     (type,failed_at)
#  index_raif_tasks_on_type_and_started_at    (type,started_at)
#
module Raif
  class Task < Raif::ApplicationRecord
    prepend Raif::Concerns::HasPromptTemplates

    include Raif::Concerns::HasLlm
    include Raif::Concerns::HasRequestedLanguage
    include Raif::Concerns::HasAvailableModelTools
    include Raif::Concerns::HasRuntimeDuration
    include Raif::Concerns::InvokesModelTools
    include Raif::Concerns::LlmResponseParsing
    include Raif::Concerns::LlmTemperature
    include Raif::Concerns::LlmOutputLimits
    include Raif::Concerns::LlmPromptCaching
    include Raif::Concerns::LlmDataRetention
    include Raif::Concerns::LlmReasoningEffort
    include Raif::Concerns::JsonSchemaDefinition
    include Raif::Concerns::RunWith

    llm_temperature 0.7

    belongs_to :creator, polymorphic: true, optional: true
    belongs_to :source, polymorphic: true, optional: true

    validates :creator, presence: true, unless: -> { Raif.config.task_creator_optional }

    has_one :raif_model_completion, as: :source, dependent: :destroy, class_name: "Raif::ModelCompletion"

    boolean_timestamp :started_at
    boolean_timestamp :completed_at
    boolean_timestamp :failed_at

    normalizes :prompt, :system_prompt, with: ->(text){ text&.strip }

    scope :completed, -> { where.not(completed_at: nil) }
    scope :failed, -> { where.not(failed_at: nil) }
    scope :in_progress, -> { where.not(started_at: nil).where(completed_at: nil, failed_at: nil) }
    scope :pending, -> { where(started_at: nil, completed_at: nil, failed_at: nil) }

    attr_accessor :files, :images

    after_initialize -> { self.available_model_tools ||= [] }
    after_initialize -> { self.run_with ||= {} }

    # A task's subclass lives in the host application and can be deleted while
    # its rows remain. Reading such a row must not raise: it is the oldest
    # rows that are most likely to name a class that is gone, and those are
    # exactly the ones Raif::ArchiveTasksJob has to serialize and the admin
    # has to list. The row's own columns are all that either path needs.
    def self.find_sti_class(type_name)
      super
    rescue ActiveRecord::SubclassNotFound
      Raif::Task
    end

    def status
      if completed_at?
        :completed
      elsif failed_at?
        :failed
      elsif started_at?
        :in_progress
      else
        :pending
      end
    end

    # The primary interface for running a task. It will hit the LLM with the task's prompt and system prompt and return a Raif::Task object.
    # It will also create a new Raif::ModelCompletion record.
    #
    # @param creator [Object, nil] The creator of the task (polymorphic association), optional
    # @param available_model_tools [Array<Class>] Optional array of model tool classes that will be provided to the LLM for it to invoke.
    # @param llm_model_key [Symbol, String] Optional key for the LLM model to use. If blank, Raif.config.default_llm_model_key will be used.
    # @param images [Array] Optional array of Raif::ModelImageInput objects to include with the prompt.
    # @param files [Array] Optional array of Raif::ModelFileInput objects to include with the prompt.
    # @param args [Hash] Additional arguments to pass to the instance of the task that is created.
    # @return [Raif::Task, nil] The task instance that was created and run.
    def self.run(creator: nil, available_model_tools: [], llm_model_key: nil, images: [], files: [], **args, &block)
      task = build_task_instance(
        creator: creator,
        available_model_tools: available_model_tools,
        llm_model_key: llm_model_key,
        images: images,
        files: files,
        started_at: Time.current,
        **args
      )

      task.save!
      task.run(&block)
      task
    rescue StandardError => e
      # An authorization veto is intentional, not a model failure - re-raise it
      # to the caller instead of logging/reporting it as an error.
      raise if e.is_a?(Raif::Errors::ModelCompletionAuthorizationError)

      # A refusal is the model's answer to this prompt, not a fault in the host app or the
      # provider, so it is logged and recorded on the task but not reported.
      if e.is_a?(Raif::Errors::RefusalError)
        logger.warn e.message
      else
        logger.error e.message
        logger.error e.backtrace.join("\n")

        Rails.error.report(e, handled: true, severity: :error, context: { component: "raif_task", action: name })
      end

      task
    end

    def run(skip_prompt_population: false, &block)
      ensure_not_redacted!
      update_columns(started_at: Time.current) if started_at.nil?

      populate_prompts unless skip_prompt_population

      # populate_prompts sets validated attributes (e.g. requested_language_key), so
      # a task that passed validation on create can be invalid now. Raise before the
      # LLM request rather than paying for a response that can't be saved.
      validate!

      streaming_block = if block_given?
        proc do |model_completion, delta, sse_event|
          update_columns(raw_response: model_completion.raw_response, updated_at: Time.current)
          block.call(model_completion, delta, sse_event)
        end
      end

      mc = llm.chat(
        messages: messages,
        source: self,
        system_prompt: system_prompt,
        response_format: response_format.to_sym,
        available_model_tools: available_model_tools,
        temperature: self.class.temperature,
        max_completion_tokens: self.class.max_completion_tokens,
        stop_sequences: self.class.stop_sequences,
        anthropic_prompt_caching_enabled: self.class.anthropic_prompt_caching_enabled,
        bedrock_prompt_caching_enabled: self.class.bedrock_prompt_caching_enabled,
        open_ai_store_responses: self.class.open_ai_store_responses,
        open_router_data_collection: self.class.open_router_data_collection,
        open_router_zdr: self.class.open_router_zdr,
        reasoning_effort: reasoning_effort_for(llm),
        long_decode: self.class.long_decode,
        &streaming_block
      )

      process_completion!(mc)
    rescue StandardError
      sync_raw_response_from_long_decode_completion
      fail_without_validation!
      raise
    end

    # Runs the task again with its saved prompts. completed_at, failed_at and
    # raw_response are cleared first, so status, the scopes and the response
    # describe this run.
    #
    # Raises before writing anything when the task is redacted, read-only or
    # invalid (ActiveRecord::RecordInvalid), has a completion in a batch Raif
    # has not finished processing (ArgumentError), has a key Raif.llm cannot
    # resolve (ArgumentError, or Raif::Errors::RetiredModelError for a retired
    # key), or is vetoed by Raif.config.model_completion_authorizer.
    def re_run(&block)
      ensure_not_redacted!
      raise ActiveRecord::ReadOnlyRecord, "#{self.class.name} is marked as readonly" if readonly?

      validate!
      ensure_no_unsettled_batch!
      # Last, so a re-run refused for another reason is not counted by the authorizer.
      llm.authorize_model_completion!(source: self)

      completion_id_floor = Raif::ModelCompletion.where(source: self).maximum(:id)
      now = Time.current
      cleared = { started_at: now, completed_at: nil, failed_at: nil, raw_response: nil, updated_at: now }
      # The row can be redacted after this object was loaded. Redaction is never
      # undone, so no match means the row is gone (reload raises) or redacted.
      if Raif::Task.where(id: id, redacted_at: nil).update_all(cleared).zero?
        reload
        ensure_not_redacted!
      end
      assign_attributes(cleared)
      clear_attribute_changes(cleared.keys)
      @re_run_completion_id_floor = completion_id_floor

      Raif::Llm.with_preauthorized_source(self) { run(skip_prompt_population: true, &block) }
    end

    # Wires a (possibly batch-resolved) Raif::ModelCompletion back into this task:
    # links it as the task's raif_model_completion, mirrors raw_response onto the
    # task, processes any tool calls the model made, and transitions the task to
    # completed (or failed, if the underlying completion failed). Called by both
    # the synchronous #run path and the batch completion handler after the
    # provider's per-entry result has been applied.
    #
    # @param model_completion [Raif::ModelCompletion]
    # @return [self]
    def process_completion!(model_completion)
      self.raif_model_completion = model_completion.becomes(Raif::ModelCompletion)

      update!(raw_response: raif_model_completion.raw_response)

      fail_truncated_completion! if self.class.fail_on_truncation

      if raif_model_completion.failed?
        # Failure detail (failure_error / failure_reason) lives on the model
        # completion; the task's `failed_at` is just a state marker.
        update!(failed_at: Time.current) unless failed_at?
      else
        process_model_tool_invocations
        update!(completed_at: Time.current) unless completed_at?
      end
      self
    end

    # Marks a persisted task failed even when it is invalid, so a task that
    # raised mid-run (including on a failed validation) still reaches a terminal
    # state. Any raw_response already received is persisted along with it.
    def fail_without_validation!
      return unless persisted?
      # A failed update! leaves its unsaved values assigned, so check what was persisted.
      return if failed_at_in_database.present?

      restore_attributes([:completed_at]) if will_save_change_to_completed_at?
      update_columns(failed_at: Time.current, raw_response: raw_response, updated_at: Time.current)
    end

    # Builds a Raif::Task and a pending Raif::ModelCompletion attached to the
    # given Raif::ModelCompletionBatch, without performing the LLM request. The
    # provider's batch-submission code reads the pending completion's request
    # fields when constructing its per-entry batch payload.
    #
    # The task is persisted with started_at: nil (state :pending). The pending
    # ModelCompletion has raif_model_completion_batch_id pointing at the batch
    # and batch_custom_id set to the value used as the provider's custom_id
    # in the batch payload. With no llm_model_key the task takes the batch's;
    # see #prepare_for_batch!.
    #
    # @param batch [Raif::ModelCompletionBatch]
    # @param batch_custom_id [String, nil] the provider custom_id; defaults to "raif_task_<task.id>"
    # @return [Raif::Task]
    # @raise [ArgumentError] when llm_model_key is given and differs from the batch's
    def self.build_for_batch(batch:, batch_custom_id: nil, creator: nil, available_model_tools: [],
      llm_model_key: nil, images: [], files: [], **args)
      task = build_task_instance(
        creator: creator,
        available_model_tools: available_model_tools,
        llm_model_key: llm_model_key,
        images: images,
        files: files,
        **args
      )

      task.prepare_for_batch!(batch: batch, batch_custom_id: batch_custom_id)
      task
    end

    # Shared (unsaved) instance builder used by both .run (sync) and
    # .build_for_batch (batch). Owns the kwarg -> new(...) wiring so a future
    # attribute only has to be added in one place. Each caller is responsible
    # for its own save! so they can keep their rescue semantics: in particular,
    # .run wants the local `task` var assigned even if save! raises so that the
    # rescue clause can still mark it failed and return it. .build_for_batch
    # leaves the save to #prepare_for_batch!, which first sets the batch's model.
    def self.build_task_instance(creator:, available_model_tools:, llm_model_key:, images:, files:, started_at: nil, **args)
      new(
        creator: creator,
        llm_model_key: llm_model_key,
        available_model_tools: available_model_tools,
        images: images,
        files: files,
        started_at: started_at,
        **args
      )
    end
    private_class_method :build_task_instance

    # Populates this task's prompts and creates the pending Raif::ModelCompletion
    # that will be sent through the batch. Mirrors Raif::Task#run's default
    # behavior: prompts are rebuilt every call unless skip_prompt_population: true
    # is passed (e.g. for re-prepare flows where the caller has hand-set prompts
    # and wants them preserved).
    #
    # The default batch_custom_id is "raif_task_<task.id>" — a task-specific
    # identifier. Other producers (non-task) should pass an explicit
    # batch_custom_id when building their own pending completions via
    # Raif::Llm#build_pending_model_completion; the only requirement is
    # uniqueness within the batch.
    #
    # The completion is built for the task's model and sent through the batch's,
    # so the two must be the same. An unsaved task with no llm_model_key, or one
    # that validation gave the default, takes the batch's key unless its class
    # overrides #default_llm_model_key. A task whose key differs from the batch's,
    # before or after its save callbacks, raises and keeps nothing.
    #
    # With batch: nil, the completion is staged for a batch the caller attaches it
    # to later; the task keeps its own key (or its default), and matching it to
    # that batch's model is the caller's job.
    #
    # The save, prompts and completion share one transaction, so a failure in any
    # of them (populate_prompts, an invalid completion, a reasoning effort level
    # the model does not accept) leaves no new rows and a saved task's prompts as
    # they were. Inside a transaction the caller already has open, an unsaved
    # task that fails can keep an id with no row, so retry with a new task.
    #
    # @param batch [Raif::ModelCompletionBatch, nil]
    # @param batch_custom_id [String, nil]
    # @param skip_prompt_population [Boolean] preserve any pre-set prompts on this
    #   task instead of rebuilding via #build_prompt / #build_system_prompt
    # @return [Raif::ModelCompletion]
    # @raise [ArgumentError] when the task's llm_model_key differs from the batch's, or
    #   an earlier preparation of this object was rolled back and left it without a row
    def prepare_for_batch!(batch:, batch_custom_id: nil, skip_prompt_population: false)
      ensure_not_redacted!

      if persisted? && !@batch_preparation_rolled_back_id.nil? && id == @batch_preparation_rolled_back_id
        raise ArgumentError, "#{self.class.name} ##{id} has no row: an earlier preparation of this object failed " \
          "inside a transaction and was rolled back. Build a new task to retry."
      end

      key_from_default = llm_model_key.blank? || (new_record? && llm_model_key_defaulted?)
      if key_from_default
        overrides_default = method(:default_llm_model_key).owner != Raif::Concerns::HasLlm
        self.llm_model_key = overrides_default || batch.nil? ? default_llm_model_key : batch.llm_model_key
      end
      ensure_batch_model_key!(batch)

      was_new = new_record?
      mc = nil
      rollback = nil
      begin
        # A savepoint, so a caller that rescues inside its own transaction keeps no
        # task from a preparation that raised.
        mc = transaction(requires_new: true) do
          save_for_batch! if new_record?
          populate_prompts unless skip_prompt_population
          save_for_batch! if changed?
          # A save callback can change the key after the check above.
          ensure_batch_model_key!(batch)

          completion = llm.build_pending_model_completion(
            **batch_model_completion_attributes,
            anthropic_prompt_caching_enabled: self.class.anthropic_prompt_caching_enabled,
            bedrock_prompt_caching_enabled: self.class.bedrock_prompt_caching_enabled,
            raif_model_completion_batch: batch,
            batch_custom_id: batch_custom_id.presence || "raif_task_#{id}"
          )
          # Replacing a previous completion destroys it, which can raise.
          self.raif_model_completion = completion
          completion
        rescue ActiveRecord::Rollback => e
          rollback = e
          raise
        end
        # transaction swallows an ActiveRecord::Rollback and returns nil.
        raise(rollback || ActiveRecord::Rollback) if mc.nil?
      ensure
        if mc.nil?
          self.llm_model_key = nil if key_from_default
          # Rails restores a new record's state at a savepoint rollback only if it
          # was saved once inside it. This one is saved twice, so it can keep an
          # id whose row is gone.
          @batch_preparation_rolled_back_id = id if was_new && persisted?
        end
      end

      mc
    end

    # Rewrites a pending batch completion built by #prepare_for_batch! from this
    # task's current messages, system prompt, and tools, keeping its batch and
    # custom_id. Use it when a host changes the task between batching and
    # submission, so the provider receives what the task now holds, formatted
    # the same way #prepare_for_batch! formats it.
    #
    # The state checks read the locked row, so a copy loaded before another
    # process submitted or failed the batch is refused. They cannot see a
    # submission whose provider request is still in flight, because
    # submit_batch! stamps the batch only after the provider accepts it, so
    # call this before submit_batch! or from an assert_submittable! override.
    # The batch is not checked through assert_submittable! because such an
    # override would then recurse.
    #
    # @param model_completion [Raif::ModelCompletion] a pending completion of this task in a batch that is not yet submitted
    # @return [Raif::ModelCompletion]
    # @raise [ArgumentError] when the completion or its batch is no longer pending, or the task's model differs from the batch's
    def refresh_pending_model_completion!(model_completion)
      model_completion.with_lock do
        batch = model_completion.raif_model_completion_batch&.reload
        unless model_completion.source == self && model_completion.pending? && batch&.status == "pending" && batch.provider_batch_id.blank?
          raise ArgumentError, "Raif::ModelCompletion ##{model_completion.id} is not a pending batch completion of #{self.class.name} ##{id}"
        end

        unless batch.llm_model_key == llm_model_key
          raise ArgumentError,
            "#{self.class.name} ##{id} uses #{llm_model_key}, but Raif::ModelCompletionBatch ##{batch.id} uses #{batch.llm_model_key}"
        end
        batch.assert_model_not_retired!

        model_completion.update!(
          llm.pending_model_completion_attributes(
            **batch_model_completion_attributes,
            raif_model_completion_batch: batch,
            batch_custom_id: model_completion.batch_custom_id
          )
        )
      end
      model_completion
    end

    def messages
      [{ "role" => "user", "content" => message_content }]
    end

    # Returns the LLM prompt for the task.
    #
    # @param creator [Object, nil] The creator of the task (polymorphic association), optional
    # @param args [Hash] Additional arguments to pass to the instance of the task that is created.
    # @return [String] The LLM prompt for the task.
    def self.prompt(creator: nil, **args)
      new(creator:, **args).build_prompt
    end

    # Returns the LLM system prompt for the task.
    #
    # @param creator [Object, nil] The creator of the task (polymorphic association), optional
    # @param args [Hash] Additional arguments to pass to the instance of the task that is created.
    # @return [String] The LLM system prompt for the task.
    def self.system_prompt(creator: nil, **args)
      new(creator:, **args).build_system_prompt
    end

    def self.json_response_schema(&block)
      if block_given?
        json_schema_definition(:json_response, &block)
      elsif schema_defined?(:json_response)
        schema_for(:json_response)
      end
    end

    # Instance method to get the JSON response schema
    # For instance-dependent schemas, builds the schema with this instance as context
    # For class-level schemas, returns the class-level schema
    def json_response_schema
      schema_for_instance(:json_response)
    end

    # Returns additional attributes to assign when creating tasks in Prompt Studio
    # (reruns, batch runs, and judge tasks). Override in your ApplicationTask or
    # task subclass to include app-specific attributes.
    #
    # @return [Hash] additional attributes to assign to the new task
    def prompt_studio_task_attributes
      {}
    end

    def build_prompt
      raise NotImplementedError, "Raif::Task subclasses must implement #build_prompt"
    end

    def build_system_prompt
      sp = Raif.config.task_system_prompt_intro
      sp = sp.call(self) if sp.respond_to?(:call)
      sp += system_prompt_language_preference if requested_language_key.present?
      sp
    end

  private

    # A redacted task is final: running it again would write its prompt back after redaction.
    def ensure_not_redacted!
      raise Raif::Errors::RedactedSourceError, "Raif::Task #{id} was redacted and cannot run again" if redacted_at?
    end

    # A re-run replaces the batch's completion, and until the batch is settled its
    # result, or a retry of its completion handler, can land on the re-running task.
    def ensure_no_unsettled_batch!
      batch_ids = Raif::ModelCompletion.where(source: self).where.not(raif_model_completion_batch_id: nil)
        .select(:raif_model_completion_batch_id)
      batch = Raif::ModelCompletionBatch.where(id: batch_ids).order(:id).detect { |b| !b.settled? }
      return if batch.nil?

      raise ArgumentError, "#{self.class.name} ##{id} has a completion in Raif::ModelCompletionBatch ##{batch.id}, " \
        "which Raif has not finished processing: #{batch.unsettled_reason}."
    end

    def ensure_batch_model_key!(batch)
      return if batch.nil? || llm_model_key == batch.llm_model_key

      raise ArgumentError, "#{self.class.name}#{" ##{id}" if persisted?} uses #{llm_model_key}, " \
        "but Raif::ModelCompletionBatch ##{batch.id} uses #{batch.llm_model_key}"
    end

    # Inside a transaction, a save callback that raises ActiveRecord::Rollback
    # makes save! return nil and keep the row instead of raising.
    def save_for_batch!
      save! || raise(ActiveRecord::RecordNotSaved.new("Failed to save the record", self))
    end

    # A failed long decode completion rolls back to its last kept hop, so the task
    # shows that text rather than a discarded hop's partial stream, or nothing.
    # A re-run adds a completion, and the has_one is unordered, so take the newest.
    # Only from this attempt: an attempt that fails before creating a completion
    # would otherwise find the earlier run's. By id, because created_at comes
    # from whichever process's clock wrote it.
    def sync_raw_response_from_long_decode_completion
      completions = Raif::ModelCompletion.where(source: self)
      if @re_run_completion_id_floor
        completions = completions.where(Raif::ModelCompletion.arel_table[:id].gt(@re_run_completion_id_floor))
      end
      completion = completions.order(:id).last
      self.raw_response = completion.raw_response if completion&.long_decode?
    end

    def batch_model_completion_attributes
      {
        messages: messages,
        source: self,
        system_prompt: system_prompt,
        response_format: response_format.to_sym,
        available_model_tools: available_model_tools,
        temperature: self.class.temperature,
        max_completion_tokens: self.class.max_completion_tokens,
        stop_sequences: self.class.stop_sequences,
        open_ai_store_responses: self.class.open_ai_store_responses,
        open_router_data_collection: self.class.open_router_data_collection,
        open_router_zdr: self.class.open_router_zdr,
        reasoning_effort: reasoning_effort_for(llm)
      }
    end

    # A declared stop sequence is a terminator, so ending on one is not a truncation.
    def fail_truncated_completion!
      return if raif_model_completion.failed?
      return unless raif_model_completion.truncated?

      # The provider adapter already marked the completion completed.
      raif_model_completion.completed_at = nil
      raif_model_completion.record_failure!(
        Raif::Errors::TruncatedResponseError.new("Response truncated (finish reason: #{raif_model_completion.response_finish_reason})")
      )
    end

    def message_content
      # If there are no images or files, just return the message content can just be a string with the prompt
      return prompt if images.blank? && files.blank?

      content = [{ "type" => "text", "text" => prompt }]

      images.each do |image|
        raise Raif::Errors::InvalidModelImageInputError,
          "Images must be a Raif::ModelImageInput: #{image.inspect}" unless image.is_a?(Raif::ModelImageInput)

        content << image
      end

      files.each do |file|
        raise Raif::Errors::InvalidFileInputError,
          "Files must be a Raif::ModelFileInput: #{file.inspect}" unless file.is_a?(Raif::ModelFileInput)

        content << file
      end

      content
    end

    def populate_prompts
      self.requested_language_key ||= creator&.preferred_language_key if creator&.respond_to?(:preferred_language_key)
      self.prompt = build_prompt
      self.system_prompt = build_system_prompt
    end

    def process_model_tool_invocations
      return unless raif_model_completion&.response_tool_calls.present?

      raif_model_completion.response_tool_calls.each do |tool_call|
        tool_klass = available_model_tools_map[tool_call["name"]]
        next unless tool_klass

        tool_klass.invoke_tool(provider_tool_call_id: tool_call["provider_tool_call_id"], tool_arguments: tool_call["arguments"], source: self)
      end
    end

  end
end
