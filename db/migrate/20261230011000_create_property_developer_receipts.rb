class CreatePropertyDeveloperReceipts < ActiveRecord::Migration[8.1]
  def change
    create_table :property_developer_receipts, id: :uuid do |t|
      t.references :property, null: false, foreign_key: true, type: :uuid
      t.references :property_installment, foreign_key: { on_delete: :nullify }, type: :uuid
      t.references :property_cheque, foreign_key: { on_delete: :nullify }, type: :uuid
      t.string :number, null: false
      t.date :received_on, null: false
      t.decimal :amount, precision: 19, scale: 4, null: false
      t.text :notes
      t.timestamps
    end

    add_index :property_developer_receipts, [ :property_id, :received_on ]
    add_index :property_developer_receipts, [ :property_id, :number ]
  end
end
