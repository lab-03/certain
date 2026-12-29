class AddPropertyPaymentDetailsAndRentRaises < ActiveRecord::Migration[8.1]
  def change
    change_table :property_installment_plans, bulk: true do |t|
      t.string :payee
      t.integer :grace_period_days, null: false, default: 0
      t.decimal :extra_amount, precision: 19, scale: 4, null: false, default: 0
      t.string :extra_frequency
      t.integer :extra_count, null: false, default: 0
    end

    change_table :property_installments, bulk: true do |t|
      t.string :payee
      t.integer :grace_period_days, null: false, default: 0
    end

    change_table :property_installment_payments, bulk: true do |t|
      t.string :payment_method
      t.string :reference_number
      t.string :payee
    end

    change_table :property_rent_contracts, bulk: true do |t|
      t.string :raise_kind, null: false, default: "percent"
      t.decimal :raise_value, precision: 19, scale: 4
      t.integer :raise_interval_months, null: false, default: 12
      t.uuid :renewed_from_id
    end
    add_index :property_rent_contracts, :renewed_from_id
    add_foreign_key :property_rent_contracts, :property_rent_contracts, column: :renewed_from_id

    change_table :property_rent_receipts, bulk: true do |t|
      t.string :payment_method
      t.string :reference_number
    end

    create_table :property_rent_raises, id: :uuid do |t|
      t.references :property_rent_contract, null: false, foreign_key: true, type: :uuid
      t.date :effective_on, null: false
      t.string :kind, null: false
      t.decimal :value, precision: 19, scale: 4, null: false
      t.string :source, null: false, default: "one_off"
      t.decimal :previous_rent, precision: 19, scale: 4, null: false
      t.decimal :resulting_rent, precision: 19, scale: 4, null: false
      t.text :notes
      t.timestamps
    end
    add_index :property_rent_raises, [ :property_rent_contract_id, :effective_on ]
  end
end
