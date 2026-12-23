# frozen_string_literal: true
# Creating an instance of this class causes the target to become converted to the new
# plate purpose
class PlateConversion < ApplicationRecord
  include Uuid::Uuidable

  belongs_to :target, class_name: 'Plate'
  belongs_to :user
  belongs_to :purpose, class_name: 'PlatePurpose'

  belongs_to :parent, class_name: 'Plate'

  attr_accessor :additional_parent_uuids

  validates :target, presence: true
  validates :purpose, presence: true
  validates :user, presence: true
  validate :validate_additional_parents

  after_create :convert_target

  private

  def convert_target
    target.convert_to(purpose)
    AssetLink.create_edge(parent, target) if parent.present?
    additional_parents.each { |plate| AssetLink.create_edge!(plate, target) unless plate == parent }
  end

  def additional_parents
    @additional_parents ||= additional_parent_uuids.present? ? Plate.with_uuid(additional_parent_uuids).to_a : []
  end

  def validate_additional_parents
    uuids = additional_parent_uuids
    return if uuids.nil?
    return if uuids.is_a?(Array) && uuids.all?(String) &&
      additional_parents.size == uuids.uniq.size && additional_parents.exclude?(target)

    errors.add(:additional_parent_uuids, 'must identify existing source plates other than the target')
  end
end
