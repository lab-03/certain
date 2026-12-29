class AddPropertyCostOfOwnershipAndPurchaseContract < ActiveRecord::Migration[8.1]
  def change
    create_table :property_developer_charges, id: :uuid do |t|
      t.references :property, null: false, foreign_key: true, type: :uuid
      t.string :kind, null: false
      t.string :label
      t.decimal :amount, precision: 19, scale: 4, null: false
      t.date :due_date
      t.string :frequency
      t.integer :installment_count, null: false, default: 1
      t.date :start_date
      t.integer :grace_period_days, null: false, default: 0
      t.string :payee
      t.text :notes
      t.timestamps
    end
    add_index :property_developer_charges, [ :property_id, :kind ]

    add_reference :property_installments, :property_developer_charge, foreign_key: true, type: :uuid

    create_table :property_purchase_contracts, id: :uuid do |t|
      t.references :property, null: false, foreign_key: true, type: :uuid, index: { unique: true }
      t.date :contractual_delivery_date
      t.integer :delivery_grace_period_days
      t.string :delay_compensation_kind
      t.decimal :delay_compensation_value, precision: 19, scale: 4
      t.decimal :delay_compensation_cap, precision: 19, scale: 4
      t.text :delay_compensation_terms
      t.text :late_payment_penalty_terms
      t.text :cancellation_triggers
      t.decimal :assignment_min_paid_percent, precision: 7, scale: 4
      t.decimal :assignment_transfer_fee, precision: 19, scale: 4
      t.boolean :assignment_requires_developer_approval
      t.boolean :assignment_developer_approved
      t.text :assignment_conditions
      t.date :handover_date
      t.text :notes
      t.timestamps
    end
  end
end
