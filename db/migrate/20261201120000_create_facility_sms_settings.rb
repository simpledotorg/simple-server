class CreateFacilitySmsSettings < ActiveRecord::Migration[6.1]
  def change
    create_table :facility_sms_settings, id: :uuid do |t|
      t.references :facility, type: :uuid, null: false, foreign_key: true, index: {unique: true}
      t.string :audience, null: false, default: "off"
      t.text :available_drugs
      t.text :notes
      t.string :source, null: false, default: "manual"
      t.references :updated_by_user, type: :uuid, foreign_key: {to_table: :users}, index: true
      t.datetime :deleted_at
      t.timestamps
    end

    add_index :facility_sms_settings, :deleted_at
  end
end
