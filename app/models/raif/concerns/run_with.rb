# frozen_string_literal: true

module Raif::Concerns::RunWith
  extend ActiveSupport::Concern

  included do
    class_attribute :_run_with_args, instance_writer: false, default: []
    # Arguments declared with redact: true. Raif::Redaction removes them from run_with.
    class_attribute :_redacted_run_with_args, instance_writer: false, default: []

    # Backward compatibility alias
    class_attribute :_task_run_args, instance_writer: false, default: []

    # Automatically serialize run_with args before validation on create
    before_validation :serialize_run_with_to_column, on: :create
  end

  class_methods do
    # Scope for querying records by run_with arguments
    # @param args [Hash] Key-value pairs to match in the run_with column
    # @example
    #   Task.having_run_with(document: doc)
    #   Task.having_run_with(user: user, options: { foo: "bar" })
    def having_run_with(**args)
      return all if args.empty?

      # Serialize args the same way we do for storage (handles GID conversion)
      serialized = serialize_run_with(args)

      # Avoid matching all records if args didn't match declared run_with arguments
      return none if args.any? && serialized.empty?

      # Use database-specific JSON containment query
      case connection.adapter_name.downcase
      when "postgresql"
        # PostgreSQL: Use JSONB containment operator
        where("run_with @> ?", serialized.to_json)
      when "mysql2", "trilogy"
        # MySQL: Use JSON_CONTAINS function
        where("JSON_CONTAINS(run_with, ?)", serialized.to_json)
      else
        raise "Unsupported database: #{connection.adapter_name}"
      end
    end

    # DSL for declaring persistent run arguments that will be serialized to the database
    # @param name [Symbol] The name of the argument
    # @param redact [Boolean] Whether Raif::Redaction removes the stored value. Set it on an
    #   argument that carries content the model reads, such as data from a licensed source.
    def run_with(name, redact: false)
      # Ensure each class has its own array copy
      self._run_with_args = _run_with_args.dup
      _run_with_args << name.to_sym
      self._redacted_run_with_args = _redacted_run_with_args + [name.to_s] if redact

      # Keep backward compatibility for _task_run_args class attribute
      self._task_run_args = _task_run_args.dup
      _task_run_args << name.to_sym

      # Define getter that pulls from run_with JSON column
      define_method(name) do
        return instance_variable_get("@#{name}") if instance_variable_defined?("@#{name}")

        value = run_with&.dig(name.to_s)
        return unless value

        instance_variable_set("@#{name}", Raif::Concerns::RunWith.deserialize_run_with_value(value))
      end

      # Define setter that stores in memory (for use during run)
      define_method("#{name}=") do |value|
        instance_variable_set("@#{name}", value)
      end
    end

    # Backward compatibility alias
    alias_method :task_run_arg, :run_with

    # Transform run args into a hash that can be stored in the run_with database column
    def serialize_run_with(args)
      serialized_args = {}
      _run_with_args.each do |arg_name|
        next unless args.key?(arg_name)

        serialized_args[arg_name.to_s] = Raif::Concerns::RunWith.serialize_run_with_value(args[arg_name])
      end

      serialized_args
    end

    # Backward compatibility alias
    alias_method :serialize_task_run_args, :serialize_run_with
  end

  # Serialize a single run_with value, converting GlobalID-able records (and
  # arrays of them) into their GID string form so the JSONB column doesn't
  # bloat with the full record payload.
  def self.serialize_run_with_value(value)
    if value.respond_to?(:to_global_id)
      value.to_global_id.to_s
    elsif value.is_a?(Array) && value.any? && value.all? { |v| v.nil? || v.respond_to?(:to_global_id) }
      value.map { |v| v&.to_global_id&.to_s }
    else
      value
    end
  end

  # Inverse of serialize_run_with_value: turn GID strings (or arrays of them)
  # back into records. RecordNotFound becomes nil so callers see the same
  # "live link, gone-record = nil" semantics for arrays as for singles.
  def self.deserialize_run_with_value(value)
    if gid_string?(value)
      locate_gid(value)
    elsif value.is_a?(Array) && value.any? && value.all? { |v| v.nil? || gid_string?(v) }
      value.map { |v| v.nil? ? nil : locate_gid(v) }
    else
      value
    end
  end

  def self.gid_string?(value)
    value.is_a?(String) && value.start_with?("gid://")
  end

  def self.locate_gid(gid)
    GlobalID::Locator.locate(gid)
  rescue ActiveRecord::RecordNotFound
    nil
  end

private

  # Automatically called before validation on create to serialize run_with args
  # Collects all declared run_with arguments from instance variables and serializes them
  # to the run_with JSON column
  def serialize_run_with_to_column
    args = {}

    # Collect all run_with args that were set via instance variables
    self.class._run_with_args.each do |arg_name|
      if instance_variable_defined?("@#{arg_name}")
        args[arg_name] = instance_variable_get("@#{arg_name}")
      end
    end

    # Merge serialized args into run_with hash if any args were set
    if args.any?
      self.run_with ||= {}
      self.run_with = self.run_with.merge(self.class.serialize_run_with(args))
    end
  end
end
