# frozen_string_literal: true

module DiscourseBoosts
  class Boost < ActiveRecord::Base
    self.table_name = "discourse_boosts"

    def self.polymorphic_class_mapping = { "Boost" => DiscourseBoosts::Boost }
    def self.polymorphic_name = polymorphic_class_mapping.invert[self] || super

    def self.available_flags
      PostActionTypeView
        .new
        .flags
        .select { |flag| flag[:enabled] && flag[:applies_to].include?(name) }
    end

    def self.available_flag_name_keys
      available_flags.map { |flag| flag[:name_key] }
    end

    def self.available_flag_ids
      available_flags.map { |flag| flag[:id] }
    end

    belongs_to :post
    belongs_to :user

    MAX_VISIBLE_LENGTH = 16
    MAX_EMOJI = 5

    EMOJI_SHORTCODE_REGEXP = /:[a-z0-9_+-]+(?::t\d)?:/
    VARIATION_SELECTOR = "\uFE0F"
    # Object replacement character, stands in for an emoji shortcode while
    # measuring so `:tada:` counts as a single visible character.
    EMOJI_PLACEHOLDER = "\uFFFC"

    validates :post_id, uniqueness: { scope: :user_id }
    validates :raw, presence: true, length: { maximum: 1000 }
    validate :raw_visible_length
    validate :raw_emoji_count

    def raw_visible_length
      return if raw.blank?

      if raw_stats[:visible_length] > MAX_VISIBLE_LENGTH
        errors.add(:raw, I18n.t("discourse_boosts.boost_too_long", count: MAX_VISIBLE_LENGTH))
      end
    end

    def raw_emoji_count
      return if raw.blank?

      if raw_stats[:emoji_count] > MAX_EMOJI
        errors.add(:raw, I18n.t("discourse_boosts.too_many_emoji", count: MAX_EMOJI))
      end
    end

    # Emoji count as one visible character each, whether they were written as a
    # shortcode (`:tada:`) or as native Unicode. Unicode is measured a grapheme
    # cluster at a time so multi-codepoint sequences (👨‍👩‍👧‍👦, 👍🏻) count as
    # one, which is what the editor shows and what it counts client side.
    def raw_stats
      emoji_count = 0
      denied = Emoji.denied || []

      clusters =
        raw
          .gsub(EMOJI_SHORTCODE_REGEXP) do |shortcode|
            next shortcode unless Emoji.exists?(shortcode[1..-2].sub(/:t\d$/, ""))
            emoji_count += 1
            EMOJI_PLACEHOLDER
          end
          .grapheme_clusters

      emoji_count += clusters.count { |cluster| unicode_emoji?(cluster, denied) }

      { visible_length: clusters.size, emoji_count: emoji_count }
    end

    # Denied emoji are left as plain text when cooking, so they don't count.
    def unicode_emoji?(cluster, denied = Emoji.denied || [])
      replacements = Emoji.unicode_replacements
      name = replacements[cluster] || replacements[cluster.delete(VARIATION_SELECTOR)]
      name.present? && denied.exclude?(name.sub(/:t\d$/, ""))
    end

    validates :cooked, presence: true

    before_validation :assign_post_user_id, on: :create
    before_validation :clean_raw, if: :will_save_change_to_raw?
    before_validation :cook_raw, if: :will_save_change_to_raw?
    after_destroy :delete_notifications

    MARKDOWN_FEATURES = %w[emoji inlineEmoji]
    MARKDOWN_IT_RULES = []

    def self.publish_add(post, boost)
      message = {
        id: post.id,
        type: :boost_added,
        boost: {
          id: boost.id,
          cooked: boost.cooked,
          user: BasicUserSerializer.new(boost.user, root: false).as_json,
        },
      }
      post.publish_message!("/topic/#{post.topic_id}", message)
    end

    def self.publish_remove(post, boost_id)
      message = { id: post.id, type: :boost_removed, boost_id: boost_id }
      post.publish_message!("/topic/#{post.topic_id}", message)
    end

    def self.cook(raw)
      PrettyText.cook(
        raw.to_s.strip,
        features_override: MARKDOWN_FEATURES,
        markdown_it_rules: MARKDOWN_IT_RULES,
      )
    end

    private

    def assign_post_user_id
      self.post_user_id ||= post&.user_id
    end

    def delete_notifications
      return if post&.user_id.blank?
      boost_notifications =
        Notification.where(
          user_id: post.user_id,
          topic_id: post.topic_id,
          post_number: post.post_number,
          notification_type: Notification.types[:boost],
        )

      boost_notifications
        .where("data::json ->> 'display_username' = ?", user.username)
        .where("data::json ->> 'username2' IS NULL AND data::json ->> 'consolidated' IS NULL")
        .destroy_all

      update_consolidated_notification(boost_notifications)
    end

    def update_consolidated_notification(boost_notifications)
      notification =
        boost_notifications
          .where("data::json ->> 'username2' IS NOT NULL")
          .where("data::json ->> 'consolidated' IS NULL")
          .first
      return unless notification

      data = notification.data_hash
      unique_usernames =
        (data[:unique_usernames] || [data[:display_username], data[:username2]]).map(&:to_s)
      return if unique_usernames.exclude?(user.username)

      remaining_usernames = unique_usernames - [user.username]

      case remaining_usernames.size
      when 0
        notification.destroy!
      when 1
        remaining_user = User.find_by(username: remaining_usernames.first)
        remaining_boost =
          DiscourseBoosts::Boost.find_by(post_id: post.id, user_id: remaining_user&.id)
        notification.update!(
          data: {
            display_username: remaining_usernames.first,
            display_name: remaining_user&.name,
            boost_raw: remaining_boost&.raw,
            topic_title: data[:topic_title],
          }.to_json,
        )
      else
        new_display_user = User.find_by(username: remaining_usernames.last)
        new_username2_user = User.find_by(username: remaining_usernames[-2])
        notification.update!(
          data:
            data.merge(
              display_username: remaining_usernames.last,
              display_name: new_display_user&.name,
              username2: remaining_usernames[-2],
              name2: new_username2_user&.name,
              count: remaining_usernames.size,
              unique_usernames: remaining_usernames,
            ).to_json,
        )
      end
    end

    def clean_raw
      self.raw = TextCleaner.clean(raw, strip_whitespaces: true, strip_zero_width_spaces: true)
    end

    def cook_raw
      self.cooked = self.class.cook(self.raw)
    end
  end
end

# == Schema Information
#
# Table name: discourse_boosts
#
#  id         :bigint           not null, primary key
#  cooked     :text             not null
#  raw        :string(1000)     not null
#  created_at :datetime         not null
#  updated_at :datetime         not null
#  post_id    :integer          not null
#  user_id    :integer          not null
#
# Indexes
#
#  index_discourse_boosts_on_post_id_and_user_id  (post_id,user_id) UNIQUE
#  index_discourse_boosts_on_user_id_and_id       (user_id,id DESC)
#
