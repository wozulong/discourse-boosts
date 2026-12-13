# frozen_string_literal: true

class BackfillPostUserIdOnDiscourseBoosts < ActiveRecord::Migration[8.0]
  disable_ddl_transaction!

  BATCH_SIZE = 10_000

  def up
    last_id = 0

    loop do
      max_id =
        DB.query_single(
          "SELECT MAX(id) FROM (SELECT id FROM discourse_boosts WHERE id > :last_id ORDER BY id ASC LIMIT :batch_size) t",
          last_id: last_id,
          batch_size: BATCH_SIZE,
        ).first
      break if max_id.nil?

      updated =
        DB.exec(<<~SQL, last_id: last_id, max_id: max_id)
          UPDATE discourse_boosts b
          SET post_user_id = p.user_id
          FROM posts p
          WHERE b.id > :last_id
            AND b.id <= :max_id
            AND b.post_user_id IS NULL
            AND p.id = b.post_id
            AND p.user_id IS NOT NULL
        SQL

      last_id = max_id
      sleep 0.05 if updated > 0
    end
  end

  def down
    # no-op
  end
end
