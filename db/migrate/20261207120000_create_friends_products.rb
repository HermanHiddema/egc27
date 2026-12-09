class CreateFriendsProducts < ActiveRecord::Migration[8.1]
  def change
    create_table :donations do |t|
      t.references :participant, null: false, foreign_key: true
      t.boolean :show_in_sponsor_list, null: false, default: false
      t.timestamps
    end

    create_table :friend_memberships do |t|
      t.references :participant, null: false, foreign_key: true
      t.string :tier, null: false
      t.string :benefits_version, null: false
      t.boolean :show_badge, null: false, default: false
      t.boolean :show_in_sponsor_list, null: false, default: false
      t.timestamps
    end
  end
end
