# frozen_string_literal: true

class AddLongDecodeHopsToRaifModelCompletions < ActiveRecord::Migration[7.1]
  def change
    add_column :raif_model_completions, :long_decode_hops, :integer
  end
end
