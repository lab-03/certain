class UniqueOneOffPropertyRentRaises < ActiveRecord::Migration[8.1]
  def up
    execute <<~SQL.squish
      DELETE FROM property_rent_raises
      WHERE id IN (
        SELECT id FROM (
          SELECT id,
                 ROW_NUMBER() OVER (
                   PARTITION BY property_rent_contract_id, effective_on
                   ORDER BY created_at, id
                 ) AS row_number
          FROM property_rent_raises
          WHERE source = 'one_off'
        ) ranked
        WHERE row_number > 1
      )
    SQL

    add_index :property_rent_raises, [ :property_rent_contract_id, :effective_on ],
              unique: true,
              where: "source = 'one_off'",
              name: "index_property_rent_raises_one_off_on_contract_and_date"
  end

  def down
    remove_index :property_rent_raises, name: "index_property_rent_raises_one_off_on_contract_and_date"
  end
end
