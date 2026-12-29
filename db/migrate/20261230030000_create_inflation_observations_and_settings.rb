class CreateInflationObservationsAndSettings < ActiveRecord::Migration[8.1]
  def change
    create_table :inflation_settings, id: :uuid do |t|
      t.references :family, null: false, foreign_key: { on_delete: :cascade }, type: :uuid, index: { unique: true }
      t.decimal :annual_rate, precision: 8, scale: 4
      t.timestamps
    end

    add_check_constraint :inflation_settings, "annual_rate IS NULL OR annual_rate > -100", name: "chk_inflation_settings_annual_rate"

    create_table :inflation_observations, id: :uuid do |t|
      t.references :family, null: false, foreign_key: { on_delete: :cascade }, type: :uuid
      t.string :currency, null: false, limit: 3
      t.date :observed_on, null: false
      t.decimal :index_value, precision: 19, scale: 6, null: false
      t.string :source_note
      t.timestamps
    end

    add_index :inflation_observations, [ :family_id, :currency, :observed_on ], unique: true, name: "idx_inflation_observations_family_currency_date"
    add_check_constraint :inflation_observations, "index_value > 0", name: "chk_inflation_observations_index_positive"
    add_check_constraint :inflation_observations, "char_length(currency) = 3", name: "chk_inflation_observations_currency_length"
  end
end
