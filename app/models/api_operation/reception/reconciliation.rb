# frozen_string_literal: true

# Sorts the payload's labware into labware Sequencescape already has, which
# is matched and left unchanged (ADR 074), and new labware, which reception
# creates. A payload labware is known if its barcode is any of a
# Sequencescape labware's barcodes, even if nothing else about it matches.
#
# A known labware must also be the same: the same type (plate or tube), the
# same number of wells, and the same contents (Reconciliation::Contents). If
# anything differs, the labware is a conflict, and the operation fails.
class ApiOperation::Reception::Reconciliation
  # The Sequencescape class and plate size for each payload labware type
  TYPES = {
    'plate96' => [Plate, 96],
    'plate384' => [Plate, 384],
    'tube' => [Tube, nil]
  }.freeze

  # @param payload_labware [Array<ApiOperation::Reception::Payload::
  #   PayloadLabware>] the payload's labware
  def initialize(payload_labware)
    @payload_labware = payload_labware
  end

  # @return [Hash{PayloadLabware => Labware}] the payload labware that
  #   Sequencescape already has, with its Sequencescape labware
  def matched
    @matched ||=
      @payload_labware.each_with_object({}) do |payload_labware, matched|
        labware = find_labware(payload_labware)
        matched[payload_labware] = labware if labware
      end
  end

  # @return [Array<PayloadLabware>] the payload labware that Sequencescape
  #   doesn't have, in payload order
  def new_labware
    @payload_labware - matched.keys
  end

  # @return [Array<Hash>] the conflicts: known labware that isn't the same,
  #   each with a :pointer and a :detail
  def errors
    @errors ||=
      begin
        contents = Contents.new(matched)
        matched.flat_map do |payload_labware, labware|
          type_conflicts(payload_labware, labware).presence ||
            contents.conflicts(payload_labware, labware)
        end
      end
  end

  private

  # The Sequencescape labware with the payload labware's barcode, in any of
  # the forms it may be stored in, if there is one.
  def find_labware(payload_labware)
    Barcode.extract_barcode(payload_labware.barcode)
      .lazy.filter_map { |barcode| labware_by_barcode[barcode] }.first
  end

  # The Sequencescape labware with any of the payload's barcodes, found in
  # one query, by each of its barcodes.
  def labware_by_barcode
    @labware_by_barcode ||=
      ::Labware.with_barcode(*@payload_labware.map(&:barcode))
        .preload(:barcodes)
        .each_with_object({}) do |labware, index|
          labware.barcodes.each { |barcode| index[barcode.barcode] = labware }
        end
  end

  def type_conflicts(payload_labware, labware)
    type, size = TYPES.fetch(payload_labware.type)
    return [] if labware.is_a?(type) && (size.nil? || labware.size == size)

    [{ pointer: "#{payload_labware.pointer}/type",
       detail: "#{payload_labware.barcode} is #{describe(labware)} in " \
               "Sequencescape, not #{describe_type(payload_labware.type)}" }]
  end

  def describe(labware)
    return "a #{labware.size}-well plate" if labware.is_a?(Plate)
    return 'a tube' if labware.is_a?(Tube)

    "a #{labware.class.name.underscore.humanize(capitalize: false)}"
  end

  def describe_type(type)
    plate_size = TYPES.fetch(type).last
    plate_size ? "a #{plate_size}-well plate" : 'a tube'
  end
end
