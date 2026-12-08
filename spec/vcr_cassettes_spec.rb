# frozen_string_literal: true

require "rails_helper"
require "ipaddr"

# Cassettes are committed to a public repository. The before_record hooks in spec/setup/vcr.rb
# scrub what we know about, and this spec catches whatever they miss: a new header, a page
# that prints the caller's address in its body, or a hand-edited cassette.
RSpec.describe "VCR cassettes" do
  # A trailing period ends a match only when a digit follows it, so "8.8.8.8." at the end of a
  # sentence is caught while a version string such as 0.25.0.0.1 is not.
  ipv4 = /(?<![\w.])(?:\d{1,3}\.){3}\d{1,3}(?!\w|\.\d)/
  # Addresses that cannot identify the recording machine: private, loopback, link-local,
  # documentation, and reserved ranges.
  non_public = %w[
    0.0.0.0/8 10.0.0.0/8 100.64.0.0/10 127.0.0.0/8 169.254.0.0/16 172.16.0.0/12 192.0.0.0/24
    192.0.2.0/24 192.168.0.0/16 198.18.0.0/15 198.51.100.0/24 203.0.113.0/24 224.0.0.0/3
  ].map { |range| IPAddr.new(range) }

  # Dotted quads reviewed as not addresses (such as four-part versions cited by web search), keyed
  # by cassette. Exempt only in that cassette's response bodies; headers and request bodies are
  # always checked. An entry its cassette no longer records fails, so stale entries get removed.
  non_address_dotted_quads = {
    "open_ai_responses/provider_managed_web_search.yml" => {
      "8.0.5.2" => "Rails release cited by web search",
      "8.1.4.1" => "Rails release cited by web search"
    },
    "open_ai_responses/provider_managed_web_search_sources.yml" => {
      "8.0.5.2" => "Rails release cited by web search",
      "8.1.4.1" => "Rails release cited by web search"
    }
  }.freeze

  public_ipv4s = lambda do |text|
    # Bodies are mostly JSON, where an escape such as \n or \u003e can come right before an
    # address; its last character would fail the lookbehind, so replace escapes with a space.
    text.to_s.gsub(/\\(?:[nrtbf"\/\\]|u\h{4})/, " ").scan(ipv4).select do |candidate|
      address = IPAddr.new(candidate)
      non_public.none? { |range| range.include?(address) }
    rescue IPAddr::InvalidAddressError
      false
    end
  end

  cassettes = Dir[File.expand_path("../vcr_cassettes/**/*.yml", __dir__)]

  it "finds cassettes to check" do
    expect(cassettes).not_to be_empty
  end

  it "drops client IP headers from both sides before recording" do
    request = VCR::Request.new(:get, "https://example.com/", "", { "X-Forwarded-For" => ["198.51.100.7"], "Accept" => ["*/*"] })
    response = VCR::Response.new(
      VCR::ResponseStatus.new(200, "OK"),
      { "x-client-ip" => ["198.51.100.7"], "Cf-Connecting-Ip" => ["198.51.100.7"], "Content-Type" => ["text/html"] },
      "ok"
    )
    interaction = VCR::HTTPInteraction.new(request, response).hook_aware

    VCR.configuration.invoke_hook(:before_record, interaction, VCR::Cassette.new("vcr_cassettes_spec_hook_check"))

    expect(interaction.request.headers.keys).to eq(["Accept"])
    expect(interaction.response.headers.keys).to eq(["Content-Type"])
  end

  it "replaces OpenRouter generation ids and drops their header before recording" do
    request = VCR::Request.new(:post, "https://openrouter.ai/api/v1/chat/completions", "{}", {})
    response = VCR::Response.new(
      VCR::ResponseStatus.new(200, "OK"),
      { "X-Generation-Id" => ["gen-1700000000-AbCdEfGhIjKlMnOpQrSt"], "Content-Type" => ["application/json"] },
      '{"id":"gen-1700000000-AbCdEfGhIjKlMnOpQrSt","text":"next-gen-ai-tools\\ngen-1700000001-XyZ"}'
    )
    interaction = VCR::HTTPInteraction.new(request, response).hook_aware

    VCR.configuration.invoke_hook(:before_record, interaction, VCR::Cassette.new("vcr_cassettes_spec_hook_check"))

    expect(interaction.response.body).to eq('{"id":"gen-abc123","text":"next-gen-ai-tools\\ngen-abc123"}')
    expect(interaction.response.headers.keys).to eq(["Content-Type"])
  end

  it "replaces OpenAI project ids in headers and bodies without touching the request body" do
    request = VCR::Request.new(:post, "https://api.openai.com/v1/responses", '{"input":"default"}', {})
    response = VCR::Response.new(
      VCR::ResponseStatus.new(200, "OK"),
      { "Openai-Project" => ["default"], "Content-Type" => ["application/json"] },
      '{"project":"proj_AbCdEf123"}'
    )
    interaction = VCR::HTTPInteraction.new(request, response).hook_aware

    VCR.configuration.invoke_hook(:before_record, interaction, VCR::Cassette.new("vcr_cassettes_spec_hook_check"))

    expect(interaction.response.headers["Openai-Project"]).to eq(["<OPENAI_PROJECT_ID>"])
    expect(interaction.response.body).to eq('{"project":"<OPENAI_PROJECT_ID>"}')
    expect(interaction.request.body).to eq('{"input":"default"}')
  end

  it "replaces hyphenated tool call ids in both bodies before recording" do
    id = "call-0a1b2c3d-4e5f-4a6b-8c7d-9e0f1a2b3c4d"
    request = VCR::Request.new(
      :post,
      "https://api.x.ai/v1/chat/completions",
      %({"tool_call_id":"#{id}-0","text":"call-me-maybe"}),
      {}
    )
    response = VCR::Response.new(
      VCR::ResponseStatus.new(200, "OK"),
      { "Content-Type" => ["application/json"] },
      %({"tool_calls":[{"id":"#{id}-0"},{"id":"#{id}"}]})
    )
    interaction = VCR::HTTPInteraction.new(request, response).hook_aware

    VCR.configuration.invoke_hook(:before_record, interaction, VCR::Cassette.new("vcr_cassettes_spec_hook_check"))

    expect(interaction.request.body).to eq('{"tool_call_id":"call-abc123","text":"call-me-maybe"}')
    expect(interaction.response.body).to eq('{"tool_calls":[{"id":"call-abc123"},{"id":"call-abc123"}]}')
  end

  it "finds a public address that follows a JSON escape" do
    expect(public_ipv4s.call('{"a":"IP:\\n8.8.8.8","b":"<td\\u003e9.9.9.9"}')).to eq(%w[8.8.8.8 9.9.9.9])
  end

  load_interactions = lambda do |path|
    YAML.safe_load_file(path, permitted_classes: [Symbol, Time, Date], aliases: true).fetch("http_interactions", [])
  end

  body_text = lambda do |interaction, side|
    body = interaction.dig(side, "body") || {}
    body["string"] || body["base64_string"]&.unpack1("m")
  end

  ip_problems = lambda do |name, interactions, allowlist = non_address_dotted_quads|
    not_addresses = allowlist.fetch(name, {})
    problems = []

    interactions.each_with_index do |interaction, index|
      %w[request response].each do |side|
        (interaction.dig(side, "headers") || {}).each do |header, values|
          if VCR_CLIENT_IP_HEADERS.any? { |ip_header| header.casecmp?(ip_header) }
            problems << "interaction #{index} #{side} header #{header}"
          end
          Array(values).each do |value|
            public_ipv4s.call(value).each { |ip| problems << "interaction #{index} #{side} header #{header}: #{ip}" }
          end
        end

        encoding = (interaction.dig(side, "headers") || {}).find { |header, _| header.casecmp?("Content-Encoding") }&.last
        encoding = Array(encoding).join(", ")
        if encoding.present? && !encoding.casecmp?("identity")
          problems << "interaction #{index} #{side} body is #{encoding}-encoded, so it cannot be scanned"
        end

        public_ipv4s.call(body_text.call(interaction, side)).each do |ip|
          next if side == "response" && not_addresses.key?(ip)

          problems << "interaction #{index} #{side} body: #{ip}"
        end
      end
    end

    problems
  end

  stale_non_addresses = lambda do |allowlist, interactions_by_name|
    allowlist.flat_map do |name, not_addresses|
      recorded = Array(interactions_by_name[name]).flat_map { |interaction| public_ipv4s.call(body_text.call(interaction, "response")) }
      not_addresses.keys.reject { |ip| recorded.include?(ip) }.map { |ip| "#{name}: #{ip}" }
    end
  end

  interaction_with = lambda do |request_headers: {}, request_body: "", response_headers: {}, response_body: ""|
    {
      "request" => { "headers" => request_headers, "body" => { "string" => request_body } },
      "response" => { "headers" => response_headers, "body" => { "string" => response_body } }
    }
  end

  describe "the client IP check" do
    allowlist = { "web_search.yml" => { "8.1.4.1" => "Rails release cited by web search" } }

    it "flags a public address in a header value" do
      interaction = interaction_with.call(response_headers: { "Via" => ["1.1 8.8.8.8"] })

      expect(ip_problems.call("web_search.yml", [interaction], allowlist)).to eq(["interaction 0 response header Via: 8.8.8.8"])
    end

    it "flags a public address in a body" do
      interaction = interaction_with.call(response_body: "Your address is 8.8.8.8.")

      expect(ip_problems.call("web_search.yml", [interaction], allowlist)).to eq(["interaction 0 response body: 8.8.8.8"])
    end

    it "flags a public address that follows a JSON escape in a body" do
      interaction = interaction_with.call(response_body: '{"text":"IP:\\n8.8.8.8"}')

      expect(ip_problems.call("web_search.yml", [interaction], allowlist)).to eq(["interaction 0 response body: 8.8.8.8"])
    end

    it "passes a listed four-part version in that cassette's response body" do
      interaction = interaction_with.call(response_body: '{"text":"Rails Versions 8.0.5.2 and 8.1.4.1"}')

      expect(ip_problems.call("web_search.yml", [interaction], allowlist)).to eq(["interaction 0 response body: 8.0.5.2"])
    end

    it "flags a listed version in another cassette, a header, or a request body" do
      elsewhere = interaction_with.call(response_body: "Rails 8.1.4.1")
      in_header = interaction_with.call(response_headers: { "X-Version" => ["8.1.4.1"] })
      in_request = interaction_with.call(request_body: "Rails 8.1.4.1")

      expect(ip_problems.call("other.yml", [elsewhere], allowlist)).to eq(["interaction 0 response body: 8.1.4.1"])
      expect(ip_problems.call("web_search.yml", [in_header, in_request], allowlist)).to eq([
        "interaction 0 response header X-Version: 8.1.4.1",
        "interaction 1 request body: 8.1.4.1"
      ])
    end

    it "reports a listed string its cassette no longer records, or a missing cassette" do
      recorded = { "web_search.yml" => [interaction_with.call(response_body: "Rails 8.0.5.2")] }

      expect(stale_non_addresses.call(allowlist, recorded)).to eq(["web_search.yml: 8.1.4.1"])
      expect(stale_non_addresses.call(allowlist, {})).to eq(["web_search.yml: 8.1.4.1"])
      expect(stale_non_addresses.call(allowlist, { "web_search.yml" => [interaction_with.call(response_body: "8.1.4.1")] })).to be_empty
    end
  end

  it "lists only non-address dotted quads that their cassettes still record" do
    library = File.expand_path("../vcr_cassettes", __dir__)
    recorded = non_address_dotted_quads.keys.to_h do |name|
      path = File.join(library, name)
      [name, File.exist?(path) ? load_interactions.call(path) : []]
    end

    stale = stale_non_addresses.call(non_address_dotted_quads, recorded)
    expect(stale).to be_empty, "Remove these from non_address_dotted_quads:\n#{stale.join("\n")}"
  end

  cassettes.each do |path|
    name = path.delete_prefix("#{File.expand_path("../vcr_cassettes", __dir__)}/")

    it "#{name} records no client IP header or public IP address" do
      problems = ip_problems.call(name, load_interactions.call(path))

      expect(problems).to be_empty, "Scrub these from #{name} (and add a filter in spec/setup/vcr.rb):\n#{problems.join("\n")}"
    end

    it "#{name} records no OpenRouter generation id" do
      interactions = load_interactions.call(path)
      problems = []

      interactions.each_with_index do |interaction, index|
        %w[request response].each do |side|
          (interaction.dig(side, "headers") || {}).each do |header, values|
            problems << "interaction #{index} #{side} header #{header}" if header.casecmp?("X-Generation-Id")
            Array(values).join(" ").scan(VCR_OPEN_ROUTER_GENERATION_ID).uniq.each do |id|
              problems << "interaction #{index} #{side} header #{header}: #{id}"
            end
          end

          body = interaction.dig(side, "body") || {}
          text = body["string"] || body["base64_string"]&.unpack1("m")
          text.to_s.scan(VCR_OPEN_ROUTER_GENERATION_ID).uniq.each do |id|
            problems << "interaction #{index} #{side} body: #{id}"
          end
        end

        interaction.dig("request", "uri").to_s.scan(VCR_OPEN_ROUTER_GENERATION_ID).uniq.each do |id|
          problems << "interaction #{index} request uri: #{id}"
        end
      end

      expect(problems).to be_empty, "Scrub these from #{name} (see VCR_OPEN_ROUTER_GENERATION_ID in spec/setup/vcr.rb):\n#{problems.join("\n")}"
    end

    it "#{name} records no OpenAI project id" do
      problems = []

      load_interactions.call(path).each_with_index do |interaction, index|
        %w[request response].each do |side|
          (interaction.dig(side, "headers") || {}).each do |header, values|
            Array(values).join(" ").scan(VCR_OPENAI_PROJECT_ID).uniq.each do |id|
              problems << "interaction #{index} #{side} header #{header}: #{id}"
            end
          end

          body = interaction.dig(side, "body") || {}
          text = body["string"] || body["base64_string"]&.unpack1("m")
          text.to_s.scan(VCR_OPENAI_PROJECT_ID).uniq.each { |id| problems << "interaction #{index} #{side} body: #{id}" }
        end

        interaction.dig("request", "uri").to_s.scan(VCR_OPENAI_PROJECT_ID).uniq.each do |id|
          problems << "interaction #{index} request uri: #{id}"
        end
      end

      expect(problems).to be_empty, "Scrub these from #{name} (see VCR_OPENAI_PROJECT_ID in spec/setup/vcr.rb):\n#{problems.join("\n")}"
    end

    it "#{name} records no hyphenated tool call id" do
      problems = []

      load_interactions.call(path).each_with_index do |interaction, index|
        %w[request response].each do |side|
          (interaction.dig(side, "headers") || {}).each do |header, values|
            Array(values).join(" ").scan(VCR_HYPHENATED_CALL_ID).uniq.each do |id|
              problems << "interaction #{index} #{side} header #{header}: #{id}"
            end
          end

          body = interaction.dig(side, "body") || {}
          text = body["string"] || body["base64_string"]&.unpack1("m")
          text.to_s.scan(VCR_HYPHENATED_CALL_ID).uniq.each { |id| problems << "interaction #{index} #{side} body: #{id}" }
        end

        interaction.dig("request", "uri").to_s.scan(VCR_HYPHENATED_CALL_ID).uniq.each do |id|
          problems << "interaction #{index} request uri: #{id}"
        end
      end

      expect(problems).to be_empty, "Scrub these from #{name} (see VCR_HYPHENATED_CALL_ID in spec/setup/vcr.rb):\n#{problems.join("\n")}"
    end
  end
end
