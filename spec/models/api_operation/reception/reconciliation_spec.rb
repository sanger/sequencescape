# frozen_string_literal: true

require 'rails_helper'

RSpec.describe ApiOperation::Reception::Reconciliation do
  subject(:reconciliation) { described_class.new(payload_labware) }

  let(:plate) { create(:plate) }
  let(:tube) { create(:sample_tube) }

  def payload_labware_with(barcode, type: 'plate96', index: 0, contents: {})
    pointer = "/labware/#{index}"
    receptacles =
      contents.each_with_index.map do |(position, names), receptacle_index|
        payload_receptacle(position, names,
                           "#{pointer}/receptacles/#{receptacle_index}")
      end
    ApiOperation::Reception::Payload::PayloadLabware.new(
      uuid: SecureRandom.uuid, barcode: barcode, type: type,
      receptacles: receptacles, pointer: pointer
    )
  end

  def payload_receptacle(position, names, pointer)
    samples =
      names.each_with_index.map do |name, index|
        payload_sample(name, "#{pointer}/samples/#{index}")
      end
    ApiOperation::Reception::Payload::PayloadReceptacle.new(
      position: position, uuid: SecureRandom.uuid, samples: samples,
      pointer: pointer
    )
  end

  # A payload sample with the supplier sample name, or with the fields given:
  # its supplier_sample_name and others
  def payload_sample(name_or_fields, pointer)
    fields = name_or_fields
    fields = { supplier_sample_name: fields } unless fields.is_a?(Hash)
    fields = fields.stringify_keys
    name = fields.delete('supplier_sample_name')
    uuid = fields.delete('uuid') || SecureRandom.uuid
    ApiOperation::Reception::Payload::PayloadSample.new(
      uuid: uuid, study_uuid: SecureRandom.uuid,
      sanger_sample_id: "SAMPLE-#{name}", supplier_sample_name: name,
      fields: fields, pointer: pointer
    )
  end

  # The supplier sample names in each well of the plate that holds samples
  def contents_of(plate)
    plate.wells.reject { it.aliquots.empty? }.to_h do |well|
      [well.map_description,
       well.samples.map { it.sample_metadata.supplier_name }]
    end
  end

  # The SQL queries the block runs, other than transaction bookkeeping
  def queries_in(&)
    queries = []
    count = ->(*, payload) { queries << payload[:sql] }
    ActiveSupport::Notifications.subscribed(count, 'sql.active_record', &)
    queries.grep_v(/\A\s*(SAVEPOINT|RELEASE|ROLLBACK|BEGIN|COMMIT)/)
  end

  context 'with a plate Sequencescape has' do
    let(:payload_labware) { [payload_labware_with(plate.human_barcode)] }

    it 'matches it to the plate' do
      expect(reconciliation.matched).to eq(payload_labware.first => plate)
    end

    it 'has no new labware' do
      expect(reconciliation.new_labware).to be_empty
    end
  end

  context 'with a tube Sequencescape has' do
    let(:payload_labware) do
      [payload_labware_with(tube.human_barcode, type: 'tube')]
    end

    it 'matches it to the tube' do
      expect(reconciliation.matched).to eq(payload_labware.first => tube)
    end
  end

  context "with another of the labware's barcodes" do
    let(:payload_labware) { [payload_labware_with('EXTERNAL-1')] }

    before { plate.barcodes.create!(barcode: 'EXTERNAL-1', format: :external) }

    it 'matches it to the labware' do
      expect(reconciliation.matched).to eq(payload_labware.first => plate)
    end
  end

  context 'with a barcode Sequencescape does not know' do
    let(:payload_labware) { [payload_labware_with('UNKNOWN-1')] }

    it 'matches nothing' do
      expect(reconciliation.matched).to be_empty
    end

    it 'is new labware' do
      expect(reconciliation.new_labware).to eq(payload_labware)
    end
  end

  context 'with known and unknown labware' do
    let(:payload_labware) do
      [payload_labware_with('UNKNOWN-1', index: 0),
       payload_labware_with(plate.human_barcode, index: 1),
       payload_labware_with('UNKNOWN-2', index: 2)]
    end

    it 'matches the known labware' do
      expect(reconciliation.matched.keys).to eq([payload_labware[1]])
    end

    it 'keeps the new labware in payload order' do
      expect(reconciliation.new_labware)
        .to eq([payload_labware[0], payload_labware[2]])
    end
  end

  context 'with several plates' do
    let(:plates) { create_list(:plate, 3) }
    # Built first, so creating the plates isn't counted
    let!(:payload_labware) do
      plates.each_with_index.map do |each_plate, index|
        payload_labware_with(each_plate.human_barcode, index:)
      end
    end
    let(:one_plate) { described_class.new([payload_labware.first]) }

    it 'looks them up with as many queries as for one' do
      expect(queries_in { reconciliation.matched }.size)
        .to eq(queries_in { one_plate.matched }.size)
    end
  end

  describe '#errors' do
    let(:plate) { create(:plate_with_untagged_wells, sample_count: 2) }
    let(:barcode) { plate.human_barcode }
    let(:contents) { contents_of(plate) }
    let(:payload_labware) do
      [payload_labware_with(barcode, type: 'plate96', contents: contents)]
    end

    before do
      # The factory makes only the wells it fills; a real plate has them all
      create(:empty_well,
             plate: plate, map: plate.maps.find_by!(description: 'H12'))
      plate.wells.each do |well|
        well.samples.each do |sample|
          sample.sample_metadata
            .update!(supplier_name: "Supplier #{well.map_description}")
        end
      end
    end

    it 'finds none when the plate is the same' do
      expect(reconciliation.errors).to be_empty
    end

    it 'finds none for new labware' do
      new_labware = [payload_labware_with('UNKNOWN-1')]
      expect(described_class.new(new_labware).errors).to be_empty
    end

    # Without contents: the plate's samples would then differ too, so the
    # one error shows the contents aren't compared after a type conflict
    context 'when the payload says tube' do
      let(:payload_labware) { [payload_labware_with(barcode, type: 'tube')] }

      it 'reports the type' do
        expect(reconciliation.errors).to eq(
          [{ pointer: '/labware/0/type',
             detail: "#{barcode} is a 96-well plate in Sequencescape, " \
                     'not a tube' }]
        )
      end
    end

    context 'when the payload says a 384-well plate' do
      let(:payload_labware) do
        [payload_labware_with(barcode, type: 'plate384')]
      end

      it 'reports the size' do
        expect(reconciliation.errors.sole[:detail])
          .to eq("#{barcode} is a 96-well plate in Sequencescape, " \
                 'not a 384-well plate')
      end
    end

    context 'when a well has another sample in the payload' do
      let(:contents) do
        contents_of(plate).merge('A1' => ['Supplier A1', 'Another'])
      end

      it 'reports the well and the number of samples' do
        expect(reconciliation.errors).to eq(
          [{ pointer: '/labware/0/receptacles/0',
             detail: "well A1 of #{barcode} has 1 sample in Sequencescape, " \
                     'not 2 samples' }]
        )
      end
    end

    context 'when a well has another supplier sample name' do
      let(:contents) { contents_of(plate).merge('A1' => ['Another']) }

      it 'reports the well' do
        expect(reconciliation.errors.sole[:detail])
          .to eq("well A1 of #{barcode} has different supplier sample " \
                 'names in Sequencescape')
      end
    end

    # As a Chromium sample has an aliquot for each of its well's tags: here,
    # one sample given with each tag of a group
    context 'when a well holds one sample in several aliquots' do
      let(:tag_group) { create(:tag_group_with_tags, tag_count: 3) }
      let(:contents) do
        uuid = SecureRandom.uuid
        contents_of(plate).merge(
          'A1' => tag_group.tags.map do |tag|
            { supplier_sample_name: 'Supplier A1', uuid: uuid,
              tag_group: tag_group.name, tag_index: tag.map_id }
          end
        )
      end

      before do
        aliquot = plate.wells.located_at('A1').first.aliquots.first
        tags = tag_group.tags.to_a
        aliquot.update!(tag: tags.first)
        tags.drop(1).each do |tag|
          create(:aliquot, receptacle: aliquot.receptacle,
                           sample: aliquot.sample, tag: tag, tag2: nil)
        end
      end

      it 'finds none, comparing the sample once, with all its tags' do
        expect(reconciliation.errors).to be_empty
      end
    end

    context 'when a well has tags' do
      let(:a1_sample) { { supplier_sample_name: 'Supplier A1' } }
      let(:contents) { contents_of(plate).merge('A1' => [a1_sample]) }

      before do
        plate.wells.located_at('A1').first.aliquots.first.update!(
          tag: create(:tag, oligo: 'ACGTACGT'),
          tag2: create(:tag, oligo: 'TTGGCCAA')
        )
      end

      context 'when the payload gives the same oligos, in lower case' do
        let(:a1_sample) do
          { supplier_sample_name: 'Supplier A1', i7: 'acgtacgt',
            i5: 'ttggccaa' }
        end

        it 'finds none' do
          expect(reconciliation.errors).to be_empty
        end
      end

      context 'when the payload gives other oligos' do
        let(:a1_sample) do
          { supplier_sample_name: 'Supplier A1', i7: 'ACGTACGT',
            i5: 'GGGGCCCC' }
        end

        it 'reports the well' do
          expect(reconciliation.errors).to eq(
            [{ pointer: '/labware/0/receptacles/0',
               detail: "well A1 of #{barcode} has different tags in " \
                       'Sequencescape' }]
          )
        end
      end

      context 'when the payload gives no tags' do
        it 'reports the well' do
          expect(reconciliation.errors.sole[:detail])
            .to end_with('has different tags in Sequencescape')
        end
      end

      context 'when the payload names a tag group Sequencescape lacks' do
        let(:a1_sample) do
          { supplier_sample_name: 'Supplier A1', tag_group: 'Unknown',
            tag_index: 1 }
        end

        it 'reports the well' do
          expect(reconciliation.errors.sole[:detail])
            .to end_with('has different tags in Sequencescape')
        end
      end
    end

    # Sequencescape keeps the Bioscan supplier name, which replaces the
    # supplier sample name
    context 'when a sample gives a Bioscan supplier name' do
      let(:contents) do
        contents_of(plate).merge(
          'A1' => [{ supplier_sample_name: 'Another',
                     bioscan_supplier_name: 'Supplier A1' }]
        )
      end

      it 'finds none, comparing the name the sample gets' do
        expect(reconciliation.errors).to be_empty
      end
    end

    context 'when the payload leaves out a well with samples' do
      let(:contents) { contents_of(plate).except('B1') }

      it 'reports the well against the plate' do
        expect(reconciliation.errors).to eq(
          [{ pointer: '/labware/0',
             detail: "well B1 of #{barcode} has 1 sample in Sequencescape, " \
                     'not 0 samples' }]
        )
      end
    end

    context 'when the payload lists an empty well' do
      let(:contents) { contents_of(plate).merge('H12' => []) }

      it 'finds none' do
        expect(reconciliation.errors).to be_empty
      end
    end

    context 'when the payload lists samples in an empty well' do
      let(:contents) { contents_of(plate).merge('H12' => ['Another']) }

      it 'reports the well' do
        expect(reconciliation.errors.sole[:detail])
          .to eq("well H12 of #{barcode} has 0 samples in Sequencescape, " \
                 'not 1 sample')
      end
    end

    context 'with a tube' do
      let(:tube) { create(:sample_tube) }
      let(:barcode) { tube.human_barcode }

      before do
        tube.samples.sole.sample_metadata.update!(supplier_name: 'Tube sample')
      end

      it 'finds none when the tube is the same' do
        payload_labware =
          [payload_labware_with(barcode, type: 'tube',
                                         contents: { nil => ['Tube sample'] })]
        expect(described_class.new(payload_labware).errors).to be_empty
      end

      it 'reports different supplier sample names' do
        payload_labware =
          [payload_labware_with(barcode, type: 'tube',
                                         contents: { nil => ['Another'] })]
        expect(described_class.new(payload_labware).errors.sole[:detail])
          .to eq("the tube of #{barcode} has different supplier sample " \
                 'names in Sequencescape')
      end

      it 'reports the type when the payload says a plate' do
        payload_labware = [payload_labware_with(barcode, type: 'plate96')]
        expect(described_class.new(payload_labware).errors).to eq(
          [{ pointer: '/labware/0/type',
             detail: "#{barcode} is a tube in Sequencescape, " \
                     'not a 96-well plate' }]
        )
      end
    end

    context 'with labware that is neither a plate nor a tube' do
      let(:tube_rack) { create(:tube_rack) }
      let(:barcode) { tube_rack.human_barcode }

      it 'names its kind in the type error' do
        payload_labware = [payload_labware_with(barcode, type: 'tube')]
        expect(described_class.new(payload_labware).errors.sole[:detail])
          .to eq("#{barcode} is a tube rack in Sequencescape, not a tube")
      end
    end

    context 'with several plates' do
      let(:plates) { create_list(:plate_with_untagged_wells, 3) }
      # Built first, so creating the plates isn't counted
      let!(:payload_labware) do
        plates.each_with_index.map do |each_plate, index|
          payload_labware_with(each_plate.human_barcode, index:)
        end
      end
      let(:one_plate) { described_class.new([payload_labware.first]) }

      it 'compares them with as many queries as for one' do
        expect(queries_in { reconciliation.errors }.size)
          .to eq(queries_in { one_plate.errors }.size)
      end
    end
  end
end
