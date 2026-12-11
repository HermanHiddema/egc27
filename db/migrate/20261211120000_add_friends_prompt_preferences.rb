class AddFriendsPromptPreferences < ActiveRecord::Migration[8.1]
  def change
    add_column :users, :friends_prompt_opted_out, :boolean, null: false, default: false
    add_column :participant_tickets, :friends_prompt_pending, :boolean, null: false, default: false
  end
end
