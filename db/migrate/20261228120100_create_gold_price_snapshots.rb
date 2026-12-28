class CreateGoldPriceSnapshots < ActiveRecord::Migration[8.1]
  def change
    create_table :gold_price_snapshots, id: :uuid do |t|
      t.string :karat, null: false
      t.decimal :dealer_buy_price, precision: 14, scale: 2, null: false
      t.decimal :dealer_sell_price, precision: 14, scale: 2, null: false
      t.string :currency, null: false, default: "EGP"
      t.string :source, null: false
      t.datetime :fetched_at, null: false

      t.timestamps
    end

    add_index :gold_price_snapshots, [ :karat, :fetched_at ]
  end
end
