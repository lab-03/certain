class CreateCashRaiseSources < ActiveRecord::Migration[8.1]
  def change
    create_table :cash_raise_sources, id: :uuid do |t|
      t.references :family, null: false, foreign_key: { on_delete: :cascade }, type: :uuid
      t.references :account, null: false, foreign_key: { on_delete: :cascade }, type: :uuid, index: { unique: true }
      t.decimal :spread_percent, precision: 7, scale: 4, null: false, default: 0
      t.decimal :fixed_fee, precision: 19, scale: 4, null: false, default: 0
      t.integer :settlement_days, null: false, default: 0
      t.boolean :excluded, null: false, default: false
      t.timestamps
    end

    add_check_constraint :cash_raise_sources, "spread_percent >= 0 AND spread_percent < 100", name: "chk_cash_raise_sources_spread"
    add_check_constraint :cash_raise_sources, "fixed_fee >= 0", name: "chk_cash_raise_sources_fixed_fee"
    add_check_constraint :cash_raise_sources, "settlement_days >= 0", name: "chk_cash_raise_sources_settlement_days"
  end
end
