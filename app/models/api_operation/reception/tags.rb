# frozen_string_literal: true

# The ways a payload sample can give its tags (Tags::Scheme and its
# subclasses), used to check the tags (Validation::TagCheck), to create the
# aliquots with them (Creation::AliquotFactory), and wherever it matters
# whether a sample has tags.
module ApiOperation::Reception::Tags
  # The ways a sample can give its tags
  SCHEMES = [Oligos].freeze

  # The fields that give a sample's tags, in any scheme
  FIELDS = SCHEMES.flat_map { it::FIELDS }.freeze

  # Fields of the work order schema's version 1 that give tags by tag group
  # and index, dual index tag set and well, or Chromium tag set and well.
  # Reception doesn't accept them: Sapio gives tags as oligos.
  REJECTED_FIELDS = %w[
    tag_group tag_index tag2_group tag2_index
    dual_index_tag_set dual_index_tag_well
    chromium_tag_group chromium_tag_well
  ].freeze

  # @param sample [ApiOperation::Reception::Payload::PayloadSample]
  # @return [Array<Class>] the schemes whose fields the sample gives: one,
  #   none, or more than one, which Validation::TagCheck reports
  def self.schemes_of(sample)
    SCHEMES.select { sample.fields.keys.intersect?(it::FIELDS) }
  end

  # @param sample [ApiOperation::Reception::Payload::PayloadSample]
  # @return [Boolean] whether the sample gives tags, in any scheme
  def self.tagged?(sample)
    sample.fields.keys.intersect?(FIELDS)
  end

  # Each scheme, given the samples that give their tags its way and no
  # other way
  #
  # @param samples [Array<ApiOperation::Reception::Payload::PayloadSample>]
  #   the samples
  # @param input [ApiOperation::Reception::Validation::Input] what the
  #   schemes' checks look at
  # @return [Hash{Class => Scheme}] each scheme, by its class
  def self.schemes_for(samples, input)
    SCHEMES.index_with do |scheme|
      scheme.new(samples.select { schemes_of(it) == [scheme] }, input)
    end
  end
end
