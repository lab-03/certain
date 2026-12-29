class CreatePropertyDeveloperStatements < ActiveRecord::Migration[8.1]
  def change
    create_table :property_developer_statements, id: :uuid do |t|
      t.references :property, null: false, foreign_key: true, type: :uuid
      t.date :statement_on, null: false
      t.decimal :balance, precision: 19, scale: 4
      t.text :notes
      t.timestamps
    end

    add_index :property_developer_statements, [ :property_id, :statement_on ]

    create_table :property_developer_statement_lines, id: :uuid do |t|
      t.references :property_developer_statement, null: false, foreign_key: true, type: :uuid, index: { name: "index_property_developer_statement_lines_on_statement_id" }
      t.date :occurred_on
      t.string :description
      t.decimal :amount, precision: 19, scale: 4, null: false
      t.string :reference
      t.timestamps
    end
  end
end
