# frozen_string_literal: true

require "rails_helper"

RSpec.describe "raif/conversation_entries/_conversation_entry", type: :view do
  let(:creator) { Raif::TestUser.create!(email: "test@example.com") }
  let(:conversation) { FB.create(:raif_conversation, creator: creator) }

  it "renders the loader partial while the response is generating" do
    entry = FB.create(:raif_conversation_entry, raif_conversation: conversation, started_at: Time.current)

    render partial: "raif/conversation_entries/conversation_entry", locals: { conversation_entry: entry }

    expect(rendered).to have_css(".conversation-entry span.raif-loader")
  end

  it "renders a host app's override of the loader partial" do
    controller.prepend_view_path(Rails.root.join("tmp/loader_override_views"))
    override = Rails.root.join("tmp/loader_override_views/raif/shared/_loader.html.erb")
    FileUtils.mkdir_p(override.dirname)
    File.write(override, %(<span class="host-loader"></span>))
    entry = FB.create(:raif_conversation_entry, raif_conversation: conversation, started_at: Time.current)

    render partial: "raif/conversation_entries/conversation_entry", locals: { conversation_entry: entry }

    expect(rendered).to have_css("span.host-loader")
    expect(rendered).not_to have_css("span.raif-loader")
  ensure
    FileUtils.rm_rf(Rails.root.join("tmp/loader_override_views"))
  end
end
