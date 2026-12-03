# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Conversation interface", type: :feature do
  let(:creator) { FB.create(:raif_test_user) }

  it "displays the conversation interface", js: true do
    stub_raif_conversation(Raif::Conversation) do |_messages|
      "I'm great how are you?"
    end

    visit chat_path
    expect(page).to have_content("Hello, how can I help you today?")

    fill_in "conversation_entry_user_message", with: "How are you today?"
    expect do
      click_button "Send"
    end.to have_enqueued_job(Raif::ConversationEntryJob)
      .and change(Raif::ConversationEntry, :count).by(1)

    perform_enqueued_jobs

    expect(page).to have_content("I'm great how are you?")

    conversation = Raif::Conversation.last
    expect(conversation.entries.count).to eq(1)

    entry = conversation.entries.last
    user = Raif::TestUser.last
    expect(entry.user_message).to eq("How are you today?")
    expect(entry.model_response_message).to eq("I'm great how are you?")
    expect(entry.raw_response).to eq("I'm great how are you?")
    expect(entry).to be_completed
    expect(entry.creator).to eq(user)
    expect(entry.raif_user_tool_invocation).to be_nil
    expect(entry.raif_conversation).to eq(conversation)
    expect(entry.raif_model_completion).to be_present

    mc = entry.raif_model_completion
    expect(mc.model_api_name).to eq("raif-test-llm")
    expect(mc.llm_model_key).to eq("raif_test_llm")
    expect(mc.parsed_response).to eq("I'm great how are you?")
  end

  it "supports streaming conversations", js: true, vcr: { cassette_name: "open_ai_responses/streaming_conversation" } do
    allow_any_instance_of(Raif::Conversation).to receive(:default_llm_model_key).and_return(:open_ai_responses_gpt_4_1_mini)
    expect(Turbo::StreamsChannel).to receive(:broadcast_render_to).exactly(1).times.and_call_original

    visit chat_path
    expect(page).to have_content("Hello, how can I help you today?")

    fill_in "conversation_entry_user_message", with: "Can you please write me a 1 paragraph poem about forecasting?"
    expect do
      click_button "Send"
    end.to have_enqueued_job(Raif::ConversationEntryJob)
      .and change(Raif::ConversationEntry, :count).by(1)

    perform_enqueued_jobs

    expect(page).to have_content("Gazing through the mist of dawn’s first light,")
    expect(page).to have_content("We chart the winds that whisper future’s song,")
    expect(page).to have_content("In patterns traced where shadows blend with bright,")
    expect(page).to have_content("A dance of data, subtle and yet strong.")
    expect(page).to have_content("The clouds may shift, the tides may turn anew,")
    expect(page).to have_content("Yet with each glimpse, our visions weave and thread,")
    expect(page).to have_content("A tapestry of chances, bold and true,")
    expect(page).to have_content("Forecasting paths where dreams and facts are wed.")

    conversation = Raif::Conversation.last
    expect(conversation.entries.count).to eq(1)

    entry = conversation.entries.last
    user = Raif::TestUser.last

    expect(entry.user_message).to eq("Can you please write me a 1 paragraph poem about forecasting?")
    expect(entry.model_response_message).to eq("Gazing through the mist of dawn’s first light,  \nWe chart the winds that whisper future’s song,  \nIn patterns traced where shadows blend with bright,  \nA dance of data, subtle and yet strong.  \nThe clouds may shift, the tides may turn anew,  \nYet with each glimpse, our visions weave and thread,  \nA tapestry of chances, bold and true,  \nForecasting paths where dreams and facts are wed.") # rubocop:disable Layout/LineLength
    expect(entry.raw_response).to eq("Gazing through the mist of dawn’s first light,  \nWe chart the winds that whisper future’s song,  \nIn patterns traced where shadows blend with bright,  \nA dance of data, subtle and yet strong.  \nThe clouds may shift, the tides may turn anew,  \nYet with each glimpse, our visions weave and thread,  \nA tapestry of chances, bold and true,  \nForecasting paths where dreams and facts are wed.") # rubocop:disable Layout/LineLength
    expect(entry).to be_completed
    expect(entry.creator).to eq(user)
    expect(entry.raif_user_tool_invocation).to be_nil
    expect(entry.raif_conversation).to eq(conversation)
    expect(entry.raif_model_completion).to be_present

    mc = entry.raif_model_completion
    expect(mc.model_api_name).to eq("gpt-4.1-mini")
    expect(mc.llm_model_key).to eq("open_ai_responses_gpt_4_1_mini")
    expect(mc.parsed_response).to eq("Gazing through the mist of dawn’s first light,  \nWe chart the winds that whisper future’s song,  \nIn patterns traced where shadows blend with bright,  \nA dance of data, subtle and yet strong.  \nThe clouds may shift, the tides may turn anew,  \nYet with each glimpse, our visions weave and thread,  \nA tapestry of chances, bold and true,  \nForecasting paths where dreams and facts are wed.") # rubocop:disable Layout/LineLength
    expect(mc.stream_response?).to eq(true)
  end

  it "supports conversations with html response format", js: true, vcr: { cassette_name: "open_ai_responses/html_response_format_conversation" } do
    allow(Raif.config).to receive(:conversation_types).and_return(["Raif::Conversations::HtmlConversationWithTools"])
    allow_any_instance_of(Raif::Conversation).to receive(:default_llm_model_key).and_return(:open_ai_responses_gpt_4_1_mini)

    visit chat_path(conversation_type: "html")
    expect(page).to have_content("What can I write you a song about?")

    fill_in "conversation_entry_user_message", with: "Can you please write me a song in the style of the Beatles?"

    expect do
      click_button "Send"
    end.to have_enqueued_job(Raif::ConversationEntryJob)
      .and change(Raif::ConversationEntry, :count).by(1)

    perform_enqueued_jobs

    conversation = Raif::Conversation.last
    expect(conversation.entries.count).to eq(1)

    entry = conversation.entries.last

    song = <<~SONG
      Verse 1:
      Woke up this morning, with the sunshine in my eyes,
      Thought about the laughter, and all those sweet goodbyes,
      London streets are calling, hear the melody so clear,
      Wake me to the magic, of the moments we hold dear.
      Chorus:
      Oh, come along and sing with me,
      Underneath the apple tree,
      Love is all we need to be,
      In this song, oh can't you see?
      Verse 2:
      Strawberry fields and penny lanes, they dance inside my mind,
      Yesterday’s a memory, tomorrow’s just a find,
      Hold my hand and let’s go flying, over worlds we’ve never known,
      Every heart a beat in time, together we’ve grown.
      Chorus:
      Oh, come along and sing with me,
      Underneath the apple tree,
      Love is all we need to be,
      In this song, oh can't you see?
      Bridge:
      Twist and shout, the night is young,
      In harmony our lives are sung,
      Hey Jude, let it be,
      Magic moments, you and me.
      Outro:
      So let the music play on, through the highs and lows,
      With love and peace, we’ll find the way wherever the wind blows.
    SONG

    expect(page).to have_content(song)

    expect(entry.user_message).to eq("Can you please write me a song in the style of the Beatles?")
    expect(entry.model_response_message).to eq("<p><strong>Verse 1:</strong></p><p>Woke up this morning, with the sunshine in my eyes,</p><p>Thought about the laughter, and all those sweet goodbyes,</p><p>London streets are calling, hear the melody so clear,</p><p>Wake me to the magic, of the moments we hold dear.</p><p><strong>Chorus:</strong></p><p>Oh, come along and sing with me,</p><p>Underneath the apple tree,</p><p>Love is all we need to be,</p><p>In this song, oh can't you see?</p><p><strong>Verse 2:</strong></p><p>Strawberry fields and penny lanes, they dance inside my mind,</p><p>Yesterday’s a memory, tomorrow’s just a find,</p><p>Hold my hand and let’s go flying, over worlds we’ve never known,</p><p>Every heart a beat in time, together we’ve grown.</p><p><strong>Chorus:</strong></p><p>Oh, come along and sing with me,</p><p>Underneath the apple tree,</p><p>Love is all we need to be,</p><p>In this song, oh can't you see?</p><p><strong>Bridge:</strong></p><p>Twist and shout, the night is young,</p><p>In harmony our lives are sung,</p><p>Hey Jude, let it be,</p><p>Magic moments, you and me.</p><p><strong>Outro:</strong></p><p>So let the music play on, through the highs and lows,</p><p>With love and peace, we’ll find the way wherever the wind blows.</p>") # rubocop:disable Layout/LineLength
  end

  it "displays conversations index" do
    user = FB.create(:raif_test_user)
    conversation1 = FB.create(:raif_conversation, creator: user, created_at: 2.days.ago)
    conversation2 = FB.create(:raif_conversation, creator: user, created_at: 1.day.ago)
    FB.create(:raif_conversation_entry, raif_conversation: conversation1)
    FB.create(:raif_conversation_entry, raif_conversation: conversation1)
    FB.create(:raif_conversation_entry, raif_conversation: conversation2)

    allow_any_instance_of(Raif::ApplicationController).to receive(:raif_current_user).and_return(user)

    visit raif.conversations_path

    expect(page).to have_content("Past Conversations")
    expect(page).to have_content("Started")
    expect(page).to have_content("Actions")
    expect(page).to have_selector("a", text: "View", count: 2)

    first("a", text: "View").click

    expect(page).to have_content("Hello, how can I help you today?")
  end

  it "shows empty state when no conversations exist" do
    user = FB.create(:raif_test_user)
    allow_any_instance_of(Raif::ApplicationController).to receive(:raif_current_user).and_return(user)

    visit raif.conversations_path

    expect(page).to have_content("Past Conversations")
    expect(page).to have_content("No conversations found.")
    expect(page).not_to have_selector("table")
  end
end
