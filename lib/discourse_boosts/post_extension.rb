# frozen_string_literal: true

module DiscourseBoosts
  module PostExtension
    def self.prepended(base)
      base.has_many :boosts,
                    -> { order(:created_at) },
                    class_name: "DiscourseBoosts::Boost",
                    dependent: :delete_all,
                    inverse_of: :post

      base.before_destroy :delete_boost_notifications
      base.after_commit :sync_boost_post_user_id, on: :update, if: :saved_change_to_user_id?
    end

    private

    def sync_boost_post_user_id
      DiscourseBoosts::Boost.where(post_id: id).update_all(post_user_id: user_id)
    end

    def delete_boost_notifications
      Notification.where(
        user_id: user_id,
        topic_id: topic_id,
        post_number: post_number,
        notification_type: Notification.types[:boost],
      ).delete_all
    end
  end
end
