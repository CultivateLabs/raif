# frozen_string_literal: true

require "rails_helper"

RSpec.describe "raif/conversation_entries/_conversation_entry", type: :view do
  let(:creator) { Raif::TestUser.create!(email: "test@example.com") }
  let(:override_views) { Rails.root.join("tmp/loader_override_views") }

  after { FileUtils.rm_rf(override_views) }

  def generating_entry(response_format:, model_response_message: nil)
    conversation = FB.create(:raif_conversation, creator: creator, response_format: response_format)
    FB.create(:raif_conversation_entry, raif_conversation: conversation, started_at: Time.current,
      model_response_message: model_response_message)
  end

  def render_entry(entry)
    render partial: "raif/conversation_entries/conversation_entry", locals: { conversation_entry: entry }
  end

  it "renders the default loader while the response is generating" do
    render_entry(generating_entry(response_format: "text"))

    expect(rendered).to have_css(".conversation-entry span.raif-loader")
  end

  %w[text html json].each do |response_format|
    it "renders a host app's loader override unsanitized in a #{response_format} conversation" do
      controller.prepend_view_path(override_views)
      FileUtils.mkdir_p(override_views.join("raif/shared"))
      File.write(override_views.join("raif/shared/_loader.html.erb"), <<~HTML)
        <div class="host-loader" role="status" data-state="busy"><svg aria-hidden="true"></svg>Loading</div>
      HTML

      render_entry(generating_entry(response_format: response_format))

      expect(rendered).to have_css("div.host-loader[role='status'][data-state='busy'] svg[aria-hidden='true']")
      expect(rendered).not_to have_css("span.raif-loader")
    end
  end

  it "shows the streamed text and cursor instead of the loader once the response has started" do
    render_entry(generating_entry(response_format: "text", model_response_message: "Partial answer"))

    expect(rendered).to have_css(".raif-streaming-cursor")
    expect(rendered).to have_text("Partial answer")
    expect(rendered).not_to have_css(".raif-loader")
  end
end
