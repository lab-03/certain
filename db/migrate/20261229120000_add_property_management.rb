class AddPropertyManagement < ActiveRecord::Migration[8.1]
  def change
    change_table :properties, bulk: true do |t|
      t.decimal :purchase_price, precision: 19, scale: 4
      t.date :purchase_date
      t.string :compound_name
      t.string :developer
      t.string :building
      t.string :unit
      t.string :floor
      t.string :map_url
      t.integer :bedrooms
      t.decimal :bathrooms, precision: 4, scale: 1
      t.decimal :garden_area, precision: 12, scale: 2
      t.decimal :roof_area, precision: 12, scale: 2
      t.string :finishing_status
      t.string :furnishing
      t.integer :parking_spaces
      t.date :delivery_date
      t.decimal :ownership_share, precision: 7, scale: 4
      t.string :occupancy_status
      t.text :details_notes
    end

    create_table :property_installment_plans, id: :uuid do |t|
      t.references :property, null: false, foreign_key: true, type: :uuid, index: { unique: true }
      t.decimal :total_amount, precision: 19, scale: 4, null: false
      t.decimal :down_payment, precision: 19, scale: 4, null: false, default: 0
      t.string :frequency, null: false
      t.integer :installment_count, null: false
      t.date :start_date, null: false
      t.text :notes
      t.timestamps
    end

    create_table :property_installments, id: :uuid do |t|
      t.references :property, null: false, foreign_key: true, type: :uuid
      t.references :property_installment_plan, foreign_key: true, type: :uuid
      t.string :kind, null: false, default: "installment"
      t.string :label
      t.integer :position, null: false, default: 0
      t.date :due_date, null: false
      t.decimal :amount, precision: 19, scale: 4, null: false
      t.decimal :paid_amount, precision: 19, scale: 4, null: false, default: 0
      t.text :notes
      t.timestamps
    end
    add_index :property_installments, [ :property_id, :due_date ]

    create_table :property_installment_payments, id: :uuid do |t|
      t.references :property_installment, null: false, foreign_key: true, type: :uuid
      t.decimal :amount, precision: 19, scale: 4, null: false
      t.date :paid_on, null: false
      t.text :notes
      t.timestamps
    end

    create_table :property_rent_contracts, id: :uuid do |t|
      t.references :property, null: false, foreign_key: true, type: :uuid
      t.string :tenant_name, null: false
      t.string :tenant_email
      t.string :tenant_phone
      t.date :start_date, null: false
      t.date :end_date, null: false
      t.decimal :rent_amount, precision: 19, scale: 4, null: false
      t.string :payment_frequency, null: false
      t.decimal :annual_increase_percent, precision: 7, scale: 4, null: false, default: 0
      t.decimal :security_deposit, precision: 19, scale: 4, null: false, default: 0
      t.string :status, null: false, default: "active"
      t.text :notes
      t.timestamps
    end
    add_index :property_rent_contracts, [ :property_id, :status ]

    create_table :property_rent_dues, id: :uuid do |t|
      t.references :property_rent_contract, null: false, foreign_key: true, type: :uuid
      t.date :due_date, null: false
      t.date :period_start, null: false
      t.date :period_end, null: false
      t.decimal :amount, precision: 19, scale: 4, null: false
      t.decimal :received_amount, precision: 19, scale: 4, null: false, default: 0
      t.timestamps
    end
    add_index :property_rent_dues, [ :property_rent_contract_id, :due_date ]

    create_table :property_rent_receipts, id: :uuid do |t|
      t.references :property_rent_due, null: false, foreign_key: true, type: :uuid
      t.decimal :amount, precision: 19, scale: 4, null: false
      t.date :received_on, null: false
      t.text :notes
      t.timestamps
    end

    create_table :property_expenses, id: :uuid do |t|
      t.references :property, null: false, foreign_key: true, type: :uuid
      t.string :category, null: false
      t.decimal :amount, precision: 19, scale: 4, null: false
      t.date :incurred_on, null: false
      t.text :notes
      t.timestamps
    end
    add_index :property_expenses, [ :property_id, :incurred_on ]

    create_table :property_attachments, id: :uuid do |t|
      t.references :attachable, polymorphic: true, null: false, type: :uuid
      t.string :category, null: false, default: "other"
      t.timestamps
    end
  end
end
