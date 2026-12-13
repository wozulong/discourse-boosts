# frozen_string_literal: true

class AddPostUserIdIdIndexToDiscourseBoosts < ActiveRecord::Migration[8.0]
  disable_ddl_transaction!

  def up
    remove_index :discourse_boosts, %i[post_user_id id], algorithm: :concurrently, if_exists: true
    add_index :discourse_boosts, %i[post_user_id id], order: { id: :desc }, algorithm: :concurrently
  end

  def down
    remove_index :discourse_boosts, %i[post_user_id id], algorithm: :concurrently, if_exists: true
  end
end
