# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Admin::Config", type: :feature do
  describe "show page" do
    it "displays the Raif configuration settings" do
      allow(Raif.config).to receive(:open_ai_api_key).and_return("oai-key-1234567890abcdef")
      allow(Raif.config).to receive(:anthropic_api_key).and_return("an-key-1234567890abcdef")
      allow(Raif.config).to receive(:mistral_api_key).and_return("mi-key-1234567890abcdef")
      allow(Raif.config).to receive(:x_ai_api_key).and_return("xa-key-1234567890abcdef")
      allow(Raif.config).to receive(:archive_partition_column).and_return(:account_id)
      allow(Raif.config).to receive(:llm_reasoning_effort_defaults).and_return({ google_gemini_4_carbon: :low })
      allow(Raif.config).to receive(:default_llm_temperature).and_return(0.35)

      visit raif.admin_config_path

      # Check page title
      expect(page).to have_content("Raif Configuration")

      # Check that sensitive keys are masked
      expect(page).to have_content("open_ai_api_key")
      expect(page).to have_content("anthropic_api_key")

      # API key should be masked
      expect(page).to have_content("oai-k********************")
      expect(page).to have_content("an-ke********************")
      expect(page).to have_content("mi-ke********************")
      expect(page).to have_content("xa-ke********************")
      expect(page).not_to have_content("mi-key-1234567890abcdef")
      expect(page).to have_content("mistral_models_enabled")
      expect(page).to have_content("x_ai_models_enabled")

      # Partition settings surface so operators can verify tenant isolation
      # before enabling archival
      expect(page).to have_content("archive_partition_column")
      expect(page).to have_content(":account_id")
      expect(page).to have_content("archive_partition_fallback")

      expect(page).to have_content("llm_reasoning_effort_defaults")
      expect(page).to have_content("google_gemini_4_carbon: low")

      expect(page).to have_content("default_llm_temperature")
      expect(page).to have_content("0.35")

      # Check for LLM registry section
      expect(page).to have_content(I18n.t("raif.admin.config.show.registered_llms"))
      expect(page).to have_content(I18n.t("raif.admin.config.show.key"))

      # Check for embedding models section
      expect(page).to have_content(I18n.t("raif.admin.config.show.registered_embedding_models"))
    end
  end
end
