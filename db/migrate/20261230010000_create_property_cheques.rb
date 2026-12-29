class CreatePropertyCheques < ActiveRecord::Migration[8.1]
  def change
    create_table :property_cheques, id: :uuid do |t|
      t.references :property, null: false, foreign_key: true, type: :uuid
      t.references :property_installment, foreign_key: { on_delete: :nullify }, type: :uuid
      t.references :property_installment_payment, foreign_key: { on_delete: :nullify }, type: :uuid
      t.uuid :replacement_cheque_id
      t.string :number, null: false
      t.string :bank, null: false
      t.decimal :amount, precision: 19, scale: 4, null: false
      t.date :due_date, null: false
      t.string :status, null: false, default: "issued"
      t.text :notes
      t.timestamps
    end

    add_index :property_cheques, [ :property_id, :due_date ]
    add_index :property_cheques, [ :property_id, :number ]
    add_index :property_cheques, :replacement_cheque_id
    add_foreign_key :property_cheques, :property_cheques, column: :replacement_cheque_id, on_delete: :nullify

    create_table :property_cheque_status_transitions, id: :uuid do |t|
      t.references :property_cheque, null: false, foreign_key: true, type: :uuid
      t.string :from_status
      t.string :to_status, null: false
      t.date :changed_on, null: false
      t.text :notes
      t.timestamps
    end
  end
end
