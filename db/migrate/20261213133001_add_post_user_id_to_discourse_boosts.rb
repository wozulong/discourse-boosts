# frozen_string_literal: true

class AddPostUserIdToDiscourseBoosts < ActiveRecord::Migration[8.0]
  def up
    unless column_exists?(:discourse_boosts, :post_user_id)
      add_column :discourse_boosts, :post_user_id, :integer
    end

    execute <<~SQL
      CREATE OR REPLACE FUNCTION sync_discourse_boost_post_user_id()
      RETURNS trigger AS $$
      BEGIN
        IF NEW.post_user_id IS NULL AND NEW.post_id IS NOT NULL THEN
          SELECT user_id INTO NEW.post_user_id FROM posts WHERE id = NEW.post_id;
        END IF;
        RETURN NEW;
      END;
      $$ LANGUAGE plpgsql;

      DROP TRIGGER IF EXISTS trg_discourse_boost_post_user_id ON discourse_boosts;
      CREATE TRIGGER trg_discourse_boost_post_user_id
        BEFORE INSERT ON discourse_boosts
        FOR EACH ROW
        WHEN (NEW.post_user_id IS NULL)
        EXECUTE FUNCTION sync_discourse_boost_post_user_id();
    SQL
  end

  def down
    execute <<~SQL
      DROP TRIGGER IF EXISTS trg_discourse_boost_post_user_id ON discourse_boosts;
      DROP FUNCTION IF EXISTS sync_discourse_boost_post_user_id();
    SQL

    if column_exists?(:discourse_boosts, :post_user_id)
      remove_column :discourse_boosts, :post_user_id
    end
  end
end
