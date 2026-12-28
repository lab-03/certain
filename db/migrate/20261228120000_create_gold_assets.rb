class CreateGoldAssets < ActiveRecord::Migration[8.1]
  def change
    create_table :gold_assets, id: :uuid do |t|
      t.string :subtype, null: false
      t.string :karat, null: false
      t.decimal :weight_grams, precision: 12, scale: 4
      t.decimal :coin_quantity, precision: 10, scale: 2
      t.decimal :purchase_price_per_gram, precision: 14, scale: 2, null: false
      t.decimal :workmanship_fees, precision: 14, scale: 2, null: false, default: 0
      t.date :purchase_date
      t.boolean :auto_update, null: false, default: true
      t.decimal :manual_buy_price, precision: 14, scale: 2
      t.decimal :manual_sell_price, precision: 14, scale: 2
      t.text :notes
      t.jsonb :locked_attributes, null: false, default: {}

      t.timestamps
    end
  end
end
