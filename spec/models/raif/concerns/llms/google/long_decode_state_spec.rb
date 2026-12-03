# frozen_string_literal: true

require "rails_helper"

RSpec.describe Raif::Concerns::Llms::Google::LongDecodeState do
  subject(:state) { described_class.new }

  def hop(parts:, finish: "CONTINUATION", token: "TOKEN", usage: {}, chunks: nil, **top_level)
    candidate = { "content" => { "role" => "model", "parts" => parts }, "finishReason" => finish, "index" => 0 }
    candidate["continuationToken"] = token if token
    candidate["groundingMetadata"] = { "groundingChunks" => chunks } if chunks
    { "candidates" => [candidate], "usageMetadata" => usage }.merge(top_level.transform_keys(&:to_s))
  end

  def parts_of(json)
    json.dig("candidates", 0, "content", "parts")
  end

  it "joins plain text across a hop boundary" do
    state.finish_hop!(hop(parts: [{ "text" => "ab" }]))

    expect(parts_of(state.merge(hop(parts: [{ "text" => "cd" }], finish: "STOP", token: nil)))).to eq([{ "text" => "abcd" }])
  end

  it "keeps a thoughtSignature text part whole" do
    state.finish_hop!(hop(parts: [{ "text" => "a", "thoughtSignature" => "s" }]))

    expect(parts_of(state.merge(hop(parts: [{ "text" => "b" }], finish: "STOP", token: nil))))
      .to eq([{ "text" => "a", "thoughtSignature" => "s" }, { "text" => "b" }])
  end

  it "keeps a function call at the boundary" do
    state.finish_hop!(hop(parts: [{ "text" => "a" }]))
    call = { "functionCall" => { "name" => "lookup", "args" => {} } }

    expect(parts_of(state.merge(hop(parts: [call], finish: "STOP", token: nil)))).to eq([{ "text" => "a" }, call])
  end

  it "sums usage across hops and adds the current hop in merge without double counting" do
    state.finish_hop!(hop(parts: [{ "text" => "a" }], usage: { "promptTokenCount" => 10, "candidatesTokenCount" => 1 }))
    state.finish_hop!(hop(parts: [{ "text" => "b" }], usage: { "promptTokenCount" => 11, "candidatesTokenCount" => 2 }))
    hop3 = hop(parts: [{ "text" => "c" }], finish: "STOP", token: nil, usage: { "promptTokenCount" => 13, "candidatesTokenCount" => 3 })

    expected = { "promptTokenCount" => 34, "candidatesTokenCount" => 6 }
    expect(state.merge(hop3)["usageMetadata"]).to include(expected)

    state.finish_hop!(hop3)
    expect(state.restore_json["usageMetadata"]).to include(expected)
  end

  it "sums a usage field present on only one hop" do
    state.finish_hop!(hop(parts: [{ "text" => "a" }], usage: { "promptTokenCount" => 10, "cachedContentTokenCount" => 4 }))
    merged = state.merge(hop(parts: [{ "text" => "b" }], finish: "STOP", token: nil, usage: { "promptTokenCount" => 12 }))

    expect(merged["usageMetadata"]).to include("promptTokenCount" => 22, "cachedContentTokenCount" => 4)
    expect(merged["usageMetadata"]).not_to have_key("thoughtsTokenCount")
  end

  it "counts a discarded hop's usage" do
    result = state.finish_hop!(hop(parts: [{ "text" => "" }], finish: "STOP", token: nil, usage: { "promptTokenCount" => 7 }))

    expect(result).to eq(:stop)
    expect(state.kept_depth).to eq(0)
    expect(state.restore_json["usageMetadata"]).to eq({ "promptTokenCount" => 7 })
    expect(state.restore_json["candidates"]).to be_nil
  end

  it "records dropped stream usage, nothing when nil" do
    state.record_dropped_stream!({ "promptTokenCount" => 5, "candidatesTokenCount" => 3 })
    state.record_dropped_stream!(nil)

    expect(state.restore_json["usageMetadata"]).to eq({ "promptTokenCount" => 5, "candidatesTokenCount" => 3 })
  end

  it "concatenates grounding chunks" do
    chunk = { "web" => { "uri" => "https://example.com/a", "title" => "A" } }
    state.finish_hop!(hop(parts: [{ "text" => "a" }], chunks: [chunk]))
    merged = state.merge(hop(parts: [{ "text" => "b" }], finish: "STOP", token: nil, chunks: [chunk]))

    expect(merged.dig("candidates", 0, "groundingMetadata", "groundingChunks")).to eq([chunk, chunk])
  end

  it "returns :guard at depth 32" do
    results = Array.new(described_class::MAX_DEPTH) { |i| state.finish_hop!(hop(parts: [{ "text" => i.to_s }], token: "T#{i}")) }

    expect(results.last).to eq(:guard)
    expect(results[0...-1]).to all(eq(:continue))
    expect(state.kept_depth).to eq(32)
    expect(state.resume_token).to eq("T31")
  end

  it "stops on CONTINUATION without a token" do
    expect(state.finish_hop!(hop(parts: [{ "text" => "a" }], token: nil))).to eq(:stop)
    expect(state.kept_depth).to eq(0)
    expect(state.resume_token).to be_nil
  end

  it "carries top-level fields from the hop" do
    feedback = { "blockReason" => "SAFETY" }
    merged = state.merge(hop(parts: [], finish: nil, token: nil, promptFeedback: feedback, modelVersion: "gemini-4-carbon"))

    expect(merged["promptFeedback"]).to eq(feedback)
    expect(merged["modelVersion"]).to eq("gemini-4-carbon")
  end

  it "merge is pure across growing chunk text" do
    state.finish_hop!(hop(parts: [{ "text" => "ab" }]))
    before = state.restore_json
    hop_so_far = hop(parts: [{ "text" => "cd" }], finish: nil, token: nil)
    hop_snapshot = hop_so_far.deep_dup

    state.merge(hop_so_far)
    merged = state.merge(hop(parts: [{ "text" => "cdef" }], finish: nil, token: nil))

    expect(state.restore_json).to eq(before)
    expect(hop_so_far).to eq(hop_snapshot)
    expect(parts_of(merged)).to eq([{ "text" => "abcdef" }])
  end

  it "restores kept content, billed usage, and CONTINUATION" do
    state.finish_hop!(hop(parts: [{ "text" => "ab" }], token: "T1", usage: { "promptTokenCount" => 10 }))
    state.finish_hop!(hop(parts: [{ "text" => "" }], finish: "STOP", token: nil, usage: { "promptTokenCount" => 12 }))

    restored = state.restore_json
    expect(parts_of(restored)).to eq([{ "text" => "ab" }])
    expect(restored.dig("candidates", 0, "finishReason")).to eq("CONTINUATION")
    expect(restored["usageMetadata"]).to eq({ "promptTokenCount" => 22 })
    expect(state.resume_token).to eq("T1")
  end
end
