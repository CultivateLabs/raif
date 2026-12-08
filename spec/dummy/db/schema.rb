# This file is auto-generated from the current state of the database. Instead
# of editing this file, please use the migrations feature of Active Record to
# incrementally modify your database, and then regenerate this schema definition.
#
# This file is the source Rails uses to define your schema when running `bin/rails
# db:schema:load`. When creating a new database, `bin/rails db:schema:load` tends to
# be faster and is potentially less error prone than running all of your
# migrations from scratch. Old migrations may fail to apply correctly if those
# migrations use external dependencies or application code.
#
# It's strongly recommended that you check this file into your version control system.

ActiveRecord::Schema[8.1].define(version: 2026_12_03_145816) do
  # These are extensions that must be enabled in order to support this database
  enable_extension "pg_catalog.plpgsql"

  create_table "active_storage_attachments", force: :cascade do |t|
    t.bigint "blob_id", null: false
    t.datetime "created_at", null: false
    t.string "name", null: false
    t.bigint "record_id", null: false
    t.string "record_type", null: false
    t.index ["blob_id"], name: "index_active_storage_attachments_on_blob_id"
    t.index ["record_type", "record_id", "name", "blob_id"], name: "index_active_storage_attachments_uniqueness", unique: true
  end

  create_table "active_storage_blobs", force: :cascade do |t|
    t.bigint "byte_size", null: false
    t.string "checksum"
    t.string "content_type"
    t.datetime "created_at", null: false
    t.string "filename", null: false
    t.string "key", null: false
    t.text "metadata"
    t.string "service_name", null: false
    t.index ["key"], name: "index_active_storage_blobs_on_key", unique: true
  end

  create_table "active_storage_variant_records", force: :cascade do |t|
    t.bigint "blob_id", null: false
    t.string "variation_digest", null: false
    t.index ["blob_id", "variation_digest"], name: "index_active_storage_variant_records_uniqueness", unique: true
  end

  create_table "documents", force: :cascade do |t|
    t.text "content"
    t.datetime "created_at", null: false
    t.string "title"
    t.datetime "updated_at", null: false
  end

  create_table "raif_agent_turns", force: :cascade do |t|
    t.datetime "completed_at"
    t.datetime "created_at", null: false
    t.integer "iteration", null: false
    t.bigint "raif_agent_id", null: false
    t.bigint "raif_model_completion_id"
    t.datetime "started_at"
    t.string "status", default: "pending", null: false
    t.datetime "tools_completed_at"
    t.datetime "updated_at", null: false
    t.index ["raif_agent_id", "iteration"], name: "index_raif_agent_turns_on_raif_agent_id_and_iteration", unique: true
    t.index ["status", "updated_at"], name: "index_raif_agent_turns_on_status_and_updated_at"
  end

  create_table "raif_agents", force: :cascade do |t|
    t.jsonb "available_model_tools", null: false
    t.datetime "canceled_at"
    t.datetime "completed_at"
    t.jsonb "conversation_history", null: false
    t.datetime "created_at", null: false
    t.bigint "creator_id", null: false
    t.string "creator_type", null: false
    t.datetime "failed_at"
    t.text "failure_reason"
    t.text "final_answer"
    t.integer "iteration_count", default: 0, null: false
    t.string "llm_model_key", null: false
    t.integer "max_iterations", default: 10, null: false
    t.datetime "redacted_at"
    t.string "requested_language_key"
    t.string "run_mode"
    t.string "run_token"
    t.jsonb "run_with"
    t.bigint "source_id"
    t.string "source_type"
    t.datetime "started_at"
    t.text "system_prompt"
    t.text "task"
    t.string "type", null: false
    t.datetime "updated_at", null: false
    t.index ["created_at"], name: "index_raif_agents_on_created_at"
    t.index ["creator_type", "creator_id"], name: "index_raif_agents_on_creator"
    t.index ["source_type", "source_id"], name: "index_raif_agents_on_source"
  end

  create_table "raif_archives", force: :cascade do |t|
    t.string "checksum_sha256", null: false
    t.bigint "compressed_bytes", null: false
    t.datetime "created_at", null: false
    t.datetime "cutoff_at", null: false
    t.bigint "first_record_id", null: false
    t.string "key", null: false
    t.bigint "last_record_id", null: false
    t.string "location", null: false
    t.string "partition_value"
    t.integer "record_count", null: false
    t.string "resource_type", null: false
    t.datetime "updated_at", null: false
    t.index ["key"], name: "index_raif_archives_on_key", unique: true
    t.index ["partition_value"], name: "index_raif_archives_on_partition_value"
    t.index ["resource_type", "first_record_id", "last_record_id"], name: "index_raif_archives_on_resource_type_and_record_id_range"
  end

  create_table "raif_conversation_entries", force: :cascade do |t|
    t.jsonb "citations"
    t.datetime "completed_at"
    t.datetime "created_at", null: false
    t.bigint "creator_id", null: false
    t.string "creator_type", null: false
    t.jsonb "execution_context"
    t.datetime "failed_at"
    t.datetime "finalized_at"
    t.string "llm_model_key"
    t.text "model_response_message"
    t.bigint "raif_conversation_id", null: false
    t.text "raw_response"
    t.datetime "redacted_at"
    t.datetime "started_at"
    t.datetime "tools_completed_at"
    t.datetime "tools_dispatched_at"
    t.datetime "updated_at", null: false
    t.text "user_message"
    t.index ["created_at"], name: "index_raif_conversation_entries_on_created_at"
    t.index ["creator_type", "creator_id"], name: "index_raif_conversation_entries_on_creator"
    t.index ["raif_conversation_id"], name: "index_raif_conversation_entries_on_raif_conversation_id"
    t.index ["tools_dispatched_at"], name: "index_raif_conversation_entries_on_tools_dispatched_at"
  end

  create_table "raif_conversations", force: :cascade do |t|
    t.jsonb "available_model_tools", null: false
    t.jsonb "available_user_tools", null: false
    t.jsonb "config", null: false
    t.integer "conversation_entries_count", default: 0, null: false
    t.datetime "created_at", null: false
    t.bigint "creator_id", null: false
    t.string "creator_type", null: false
    t.boolean "generating_entry_response", default: false, null: false
    t.datetime "latest_entry_at"
    t.integer "llm_messages_max_length"
    t.string "llm_model_key", null: false
    t.string "requested_language_key"
    t.integer "response_format", default: 0, null: false
    t.bigint "source_id"
    t.string "source_type"
    t.bigint "subject_id"
    t.string "subject_type"
    t.text "system_prompt"
    t.string "type", null: false
    t.datetime "updated_at", null: false
    t.index ["created_at"], name: "index_raif_conversations_on_created_at"
    t.index ["creator_type", "creator_id"], name: "index_raif_conversations_on_creator"
    t.index ["source_type", "source_id"], name: "index_raif_conversations_on_source"
    t.index ["subject_type", "subject_id"], name: "index_raif_conversations_on_subject"
  end

  create_table "raif_inference_cost_events", force: :cascade do |t|
    t.integer "cache_creation_input_tokens"
    t.integer "cache_read_input_tokens"
    t.datetime "completion_completed_at"
    t.datetime "completion_failed_at"
    t.integer "completion_tokens"
    t.datetime "created_at", null: false
    t.datetime "incurred_at", null: false
    t.string "llm_model_key", null: false
    t.jsonb "metadata"
    t.string "model_api_name", null: false
    t.bigint "original_model_completion_id", null: false
    t.decimal "output_token_cost", precision: 10, scale: 6
    t.decimal "prompt_token_cost", precision: 10, scale: 6
    t.integer "prompt_tokens"
    t.bigint "raif_archive_id"
    t.bigint "raif_model_completion_batch_id"
    t.bigint "raif_model_completion_id"
    t.bigint "raif_task_archive_id"
    t.integer "retry_count", default: 0, null: false
    t.string "source_class_name"
    t.bigint "source_id"
    t.string "source_type"
    t.decimal "total_cost", precision: 10, scale: 6
    t.integer "total_tokens"
    t.datetime "updated_at", null: false
    t.index ["incurred_at"], name: "index_raif_inference_cost_events_on_incurred_at"
    t.index ["original_model_completion_id"], name: "index_raif_inference_cost_events_on_original_completion_id"
    t.index ["raif_archive_id"], name: "index_raif_inference_cost_events_on_raif_archive_id"
    t.index ["raif_model_completion_id"], name: "index_raif_inference_cost_events_on_raif_model_completion_id", unique: true
    t.index ["raif_task_archive_id"], name: "index_raif_inference_cost_events_on_raif_task_archive_id"
    t.index ["source_type", "incurred_at"], name: "index_raif_inference_cost_events_on_source_type_incurred_at"
    t.index ["source_type", "source_id"], name: "index_raif_inference_cost_events_on_source_type_and_source_id"
  end

  create_table "raif_model_completion_batches", force: :cascade do |t|
    t.string "completion_handler_class_name"
    t.datetime "created_at", null: false
    t.bigint "creator_id"
    t.string "creator_type"
    t.datetime "ended_at"
    t.datetime "failed_at"
    t.string "failure_error"
    t.text "failure_reason"
    t.datetime "handler_dispatched_at"
    t.string "llm_model_key", null: false
    t.jsonb "metadata"
    t.string "model_api_name", null: false
    t.datetime "next_poll_at"
    t.decimal "output_token_cost", precision: 10, scale: 6
    t.decimal "prompt_token_cost", precision: 10, scale: 6
    t.string "provider_batch_id"
    t.jsonb "provider_response"
    t.jsonb "request_counts"
    t.datetime "results_fetched_at"
    t.datetime "started_at"
    t.string "status", default: "pending", null: false
    t.datetime "submitted_at"
    t.decimal "total_cost", precision: 10, scale: 6
    t.string "type", null: false
    t.datetime "updated_at", null: false
    t.index ["creator_type", "creator_id"], name: "index_raif_model_completion_batches_on_creator"
    t.index ["next_poll_at"], name: "index_raif_model_completion_batches_on_next_poll_at"
    t.index ["provider_batch_id"], name: "index_raif_model_completion_batches_on_provider_batch_id"
    t.index ["status"], name: "index_raif_model_completion_batches_on_status"
    t.index ["submitted_at"], name: "index_raif_model_completion_batches_on_submitted_at"
    t.index ["type"], name: "index_raif_model_completion_batches_on_type"
  end

  create_table "raif_model_completions", force: :cascade do |t|
    t.jsonb "available_model_tools", null: false
    t.string "batch_custom_id"
    t.integer "cache_creation_input_tokens"
    t.integer "cache_read_input_tokens"
    t.jsonb "citations"
    t.datetime "completed_at"
    t.integer "completion_tokens"
    t.datetime "created_at", null: false
    t.datetime "failed_at"
    t.string "failure_error"
    t.text "failure_reason"
    t.text "failure_response_body"
    t.integer "failure_response_status"
    t.string "llm_model_key", null: false
    t.integer "max_completion_tokens"
    t.jsonb "messages", null: false
    t.string "model_api_name", null: false
    t.decimal "output_token_cost", precision: 10, scale: 6
    t.decimal "prompt_token_cost", precision: 10, scale: 6
    t.integer "prompt_tokens"
    t.bigint "raif_model_completion_batch_id"
    t.text "raw_response"
    t.jsonb "request_settings"
    t.jsonb "response_array"
    t.string "response_finish_reason"
    t.integer "response_format", default: 0, null: false
    t.string "response_format_parameter"
    t.string "response_id"
    t.jsonb "response_tool_calls"
    t.integer "retry_count", default: 0, null: false
    t.bigint "source_id"
    t.string "source_type"
    t.datetime "started_at"
    t.boolean "stream_response", default: false, null: false
    t.text "system_prompt"
    t.decimal "temperature", precision: 5, scale: 3
    t.string "tool_choice"
    t.decimal "total_cost", precision: 10, scale: 6
    t.integer "total_tokens"
    t.datetime "updated_at", null: false
    t.integer "long_decode_hops"
    t.index ["batch_custom_id"], name: "index_raif_model_completions_on_batch_custom_id"
    t.index ["completed_at"], name: "index_raif_model_completions_on_completed_at"
    t.index ["created_at"], name: "index_raif_model_completions_on_created_at"
    t.index ["failed_at"], name: "index_raif_model_completions_on_failed_at"
    t.index ["raif_model_completion_batch_id", "batch_custom_id"], name: "index_raif_model_completions_on_batch_id_and_custom_id", unique: true, where: "(raif_model_completion_batch_id IS NOT NULL)"
    t.index ["raif_model_completion_batch_id"], name: "index_raif_model_completions_on_raif_model_completion_batch_id"
    t.index ["source_type", "source_id"], name: "index_raif_model_completions_on_source"
    t.index ["started_at"], name: "index_raif_model_completions_on_started_at"
  end

  create_table "raif_model_tool_invocations", force: :cascade do |t|
    t.datetime "canceled_at"
    t.datetime "completed_at"
    t.string "completion_mode", default: "automatic", null: false
    t.datetime "created_at", null: false
    t.datetime "deadline_at"
    t.string "execution_token"
    t.datetime "failed_at"
    t.text "failure_reason"
    t.datetime "lease_expires_at"
    t.integer "position"
    t.string "provider_tool_call_id"
    t.bigint "raif_agent_turn_id"
    t.jsonb "result", null: false
    t.bigint "source_id", null: false
    t.string "source_type", null: false
    t.datetime "started_at"
    t.jsonb "tool_arguments", null: false
    t.string "tool_type", null: false
    t.datetime "updated_at", null: false
    t.index ["deadline_at"], name: "index_raif_model_tool_invocations_on_deadline_at"
    t.index ["raif_agent_turn_id"], name: "index_raif_model_tool_invocations_on_raif_agent_turn_id"
    t.index ["source_type", "source_id"], name: "index_raif_model_tool_invocations_on_source"
  end

  create_table "raif_prompt_studio_batch_run_items", force: :cascade do |t|
    t.bigint "batch_run_id", null: false
    t.datetime "created_at", null: false
    t.bigint "judge_task_id"
    t.jsonb "metadata"
    t.bigint "result_task_id"
    t.bigint "source_task_id", null: false
    t.string "status", default: "pending", null: false
    t.datetime "updated_at", null: false
    t.index ["batch_run_id"], name: "index_raif_prompt_studio_batch_run_items_on_batch_run_id"
    t.index ["judge_task_id"], name: "index_raif_prompt_studio_batch_run_items_on_judge_task_id"
    t.index ["result_task_id"], name: "index_raif_prompt_studio_batch_run_items_on_result_task_id"
    t.index ["source_task_id"], name: "index_raif_prompt_studio_batch_run_items_on_source_task_id"
    t.index ["status"], name: "index_raif_prompt_studio_batch_run_items_on_status"
  end

  create_table "raif_prompt_studio_batch_runs", force: :cascade do |t|
    t.datetime "completed_at"
    t.integer "completed_count", default: 0, null: false
    t.datetime "created_at", null: false
    t.datetime "failed_at"
    t.integer "failed_count", default: 0, null: false
    t.jsonb "judge_config", null: false
    t.string "judge_llm_model_key"
    t.string "judge_type"
    t.string "llm_model_key", null: false
    t.datetime "started_at"
    t.string "task_type", null: false
    t.integer "total_count", default: 0, null: false
    t.datetime "updated_at", null: false
  end

  create_table "raif_tasks", force: :cascade do |t|
    t.jsonb "available_model_tools", null: false
    t.datetime "completed_at"
    t.datetime "created_at", null: false
    t.bigint "creator_id"
    t.string "creator_type"
    t.datetime "failed_at"
    t.string "llm_model_key", null: false
    t.text "prompt"
    t.boolean "prompt_studio_run", default: false, null: false
    t.text "raw_response"
    t.datetime "redacted_at"
    t.string "requested_language_key"
    t.integer "response_format", default: 0, null: false
    t.jsonb "run_with"
    t.bigint "source_id"
    t.string "source_type"
    t.datetime "started_at"
    t.text "system_prompt"
    t.string "type", null: false
    t.datetime "updated_at", null: false
    t.index ["completed_at"], name: "index_raif_tasks_on_completed_at"
    t.index ["created_at"], name: "index_raif_tasks_on_created_at"
    t.index ["creator_type", "creator_id"], name: "index_raif_tasks_on_creator"
    t.index ["failed_at"], name: "index_raif_tasks_on_failed_at"
    t.index ["source_type", "source_id"], name: "index_raif_tasks_on_source"
    t.index ["started_at"], name: "index_raif_tasks_on_started_at"
    t.index ["type", "completed_at"], name: "index_raif_tasks_on_type_and_completed_at"
    t.index ["type", "failed_at"], name: "index_raif_tasks_on_type_and_failed_at"
    t.index ["type", "started_at"], name: "index_raif_tasks_on_type_and_started_at"
    t.index ["type"], name: "index_raif_tasks_on_type"
  end

  create_table "raif_test_users", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.string "email"
    t.datetime "updated_at", null: false
  end

  create_table "raif_user_tool_invocations", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.bigint "raif_conversation_entry_id", null: false
    t.jsonb "tool_settings", null: false
    t.string "type", null: false
    t.datetime "updated_at", null: false
    t.index ["raif_conversation_entry_id"], name: "index_raif_user_tool_invocations_on_raif_conversation_entry_id"
  end

  add_foreign_key "active_storage_attachments", "active_storage_blobs", column: "blob_id"
  add_foreign_key "active_storage_variant_records", "active_storage_blobs", column: "blob_id"
  add_foreign_key "raif_conversation_entries", "raif_conversations"
  add_foreign_key "raif_inference_cost_events", "raif_model_completions", on_delete: :nullify
  add_foreign_key "raif_model_completions", "raif_model_completion_batches"
  add_foreign_key "raif_prompt_studio_batch_run_items", "raif_prompt_studio_batch_runs", column: "batch_run_id"
  add_foreign_key "raif_prompt_studio_batch_run_items", "raif_tasks", column: "judge_task_id"
  add_foreign_key "raif_prompt_studio_batch_run_items", "raif_tasks", column: "result_task_id"
  add_foreign_key "raif_prompt_studio_batch_run_items", "raif_tasks", column: "source_task_id"
  add_foreign_key "raif_user_tool_invocations", "raif_conversation_entries"
end
