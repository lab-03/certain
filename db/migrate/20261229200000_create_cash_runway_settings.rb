class CreateCashRunwaySettings < ActiveRecord::Migration[8.1]
  def change
    create_table :cash_runway_settings, id: :uuid do |t|
      t.references :family, null: false, foreign_key: { on_delete: :cascade }, type: :uuid, index: { unique: true }
      t.decimal :safety_buffer, precision: 19, scale: 4, default: 0, null: false
      t.decimal :monthly_income_override, precision: 19, scale: 4
      t.decimal :monthly_spending_override, precision: 19, scale: 4
      t.uuid :excluded_category_ids, array: true, default: [], null: false
      t.integer :horizon_months, default: 12, null: false
      t.boolean :continue_rent, default: false, null: false
      t.timestamps
    end

    add_check_constraint :cash_runway_settings, "safety_buffer >= 0", name: "chk_cash_runway_settings_safety_buffer"
    add_check_constraint :cash_runway_settings, "monthly_income_override IS NULL OR monthly_income_override >= 0", name: "chk_cash_runway_settings_income_override"
    add_check_constraint :cash_runway_settings, "monthly_spending_override IS NULL OR monthly_spending_override >= 0", name: "chk_cash_runway_settings_spending_override"
    add_check_constraint :cash_runway_settings, "horizon_months IN (12, 24)", name: "chk_cash_runway_settings_horizon_months"
  end
end
