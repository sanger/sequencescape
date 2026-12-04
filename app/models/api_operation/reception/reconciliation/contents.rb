# frozen_string_literal: true

# Compares a known labware's contents with what the payload gives for it:
# each well (or the tube) must hold the same number of samples, with the same
# supplier names and the same tags. Each sample counts once, however many
# aliquots it has (a Chromium sample has one for each tag), and its supplier
# name is the one it gets (PayloadSample#supplier_name). Tags are compared by
# their oligos, ignoring case, as the tag clash check compares them; tags the
# payload gives but Sequencescape can't find count as different. A well the
# payload doesn't list counts as empty.
class ApiOperation::Reception::Reconciliation::Contents
  # Loaded with the known labware, to compare their contents
  CONTENTS = {
    receptacles: [:map,
                  { aliquots: [{ sample: :sample_metadata }, :tag, :tag2] }]
  }.freeze

  # The tags of a payload sample whose tags Sequencescape can't find: never
  # the same as any aliquot's
  UNKNOWN_TAGS = [%w[? ?]].freeze

  # Loads the known labware's contents, to compare them in #conflicts
  #
  # @param matched [Hash{ApiOperation::Reception::Payload::PayloadLabware =>
  #   Labware}] the known labware, by its payload labware
  def initialize(matched)
    @matched = matched
    ActiveRecord::Associations::Preloader
      .new(records: matched.values.uniq, associations: CONTENTS).call
  end

  # @param payload_labware [ApiOperation::Reception::Payload::PayloadLabware]
  #   a known labware, as the payload gives it
  # @param labware [Labware] the Sequencescape labware
  # @return [Array<Hash>] the conflicts, each with a :pointer and a :detail
  def conflicts(payload_labware, labware)
    samples = samples_by_position(labware)
    receptacles = payload_labware.receptacles.index_by(&:position)
    (samples.keys | receptacles.keys).filter_map do |position|
      receptacle_conflict(payload_labware, position, receptacles[position],
                          samples.fetch(position, []))
    end
  end

  private

  # The samples in each of the labware's receptacles that hold any, each as
  # its supplier name and its tags: by well for a plate, under nil for a tube
  def samples_by_position(labware)
    labware.receptacles.reject { it.aliquots.empty? }.to_h do |receptacle|
      [labware.is_a?(Plate) ? receptacle.map.description : nil,
       known_samples(receptacle)]
    end
  end

  def known_samples(receptacle)
    receptacle.aliquots.group_by(&:sample).map do |sample, aliquots|
      [sample.sample_metadata.supplier_name,
       tags(aliquots.map { [it.tag&.oligo, it.tag2&.oligo] })]
    end
  end

  # A receptacle the payload doesn't list has no samples, and its problem is
  # reported against the labware
  def receptacle_conflict(payload_labware, position, receptacle, samples)
    given = payload_samples(receptacle)
    return if given.tally == samples.tally

    { pointer: receptacle ? receptacle.pointer : payload_labware.pointer,
      detail: "#{place(position)} of #{payload_labware.barcode} " \
              "#{difference(given, samples)}" }
  end

  # The receptacle's samples, each once, as its supplier name and its tags
  def payload_samples(receptacle)
    return [] unless receptacle

    receptacle.samples.group_by(&:uuid).values.map do |entries|
      [entries.first.supplier_name, tags(entries.flat_map { oligos(it) })]
    end
  end

  # The oligo pairs of the sample's aliquots, as its scheme gives them: one
  # pair without tags for a sample without tags
  def oligos(sample)
    scheme = ApiOperation::Reception::Tags.schemes_of(sample).first
    return [[nil, nil]] unless scheme

    pairs = schemes.fetch(scheme).oligos(sample)
    pairs.flatten.compact.empty? ? UNKNOWN_TAGS : pairs
  end

  # Each scheme, given the known labware's samples, for their oligos. Their
  # tags aren't checked, so a tag that can't be found gives no oligo.
  def schemes
    @schemes ||= ApiOperation::Reception::Tags.schemes_for(
      @matched.keys.flat_map(&:receptacles).flat_map(&:samples), nil
    )
  end

  # The oligo pairs, ignoring case and order
  def tags(pairs)
    pairs.map { |pair| pair.map { it&.upcase } }.sort_by(&:to_s)
  end

  def place(position)
    position ? "well #{position}" : 'the tube'
  end

  # What differs, between the samples the payload gives and those
  # Sequencescape has
  def difference(given, samples)
    if given.size != samples.size
      "has #{sample_count(samples.size)} in Sequencescape, " \
        "not #{sample_count(given.size)}"
    elsif given.map(&:first).tally != samples.map(&:first).tally
      'has different supplier sample names in Sequencescape'
    else
      'has different tags in Sequencescape'
    end
  end

  def sample_count(count)
    "#{count} #{'sample'.pluralize(count)}"
  end
end
