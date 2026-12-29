class CreatePropertyComparables < ActiveRecord::Migration[8.1]
  def change
    create_table :property_comparables, id: :uuid do |t|
      t.references :property, null: false, foreign_key: true, type: :uuid
      t.decimal :price, precision: 19, scale: 4, null: false
      t.decimal :area_sqm, precision: 12, scale: 2, null: false
      t.string :finishing
      t.string :delivery_status
      t.date :delivery_date
      t.string :pricing_kind, null: false, default: "cash"
      t.decimal :upfront_amount, precision: 19, scale: 4
      t.integer :remaining_term_months
      t.string :source_url
      t.date :listed_on, null: false
      t.text :notes
      t.boolean :excluded, null: false, default: false
      t.timestamps
    end
    add_index :property_comparables, [ :property_id, :listed_on ]
  end
end
