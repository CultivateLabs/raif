# frozen_string_literal: true

require "rails_helper"

RSpec.describe Raif::Utils::NullBytes do
  describe ".strip" do
    it "removes null bytes from strings at any depth" do
      expect(described_class.strip("a\u0000b" => ["x\u0000", { "y" => "\u0000z" }])).to eq("a\u0000b" => ["x", { "y" => "z" }])
    end

    it "returns other values unchanged" do
      expect([1, nil, true, :a].map { |value| described_class.strip(value) }).to eq([1, nil, true, :a])
    end
  end
end
