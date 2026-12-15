# frozen_string_literal: true

require 'rails_helper'

RSpec.describe ApiOperation::Reception::Validation::SampleFieldCheck do
  subject(:check) { described_class.new(input) }

  let(:input) do
    ApiOperation::Reception::Validation::Input.build([labware], [labware])
  end
  let(:labware) do
    ApiOperation::Reception::Payload::PayloadLabware.new(
      uuid: SecureRandom.uuid, barcode: 'BARCODE-1', type: 'plate96',
      receptacles: receptacles, pointer: '/labware/0'
    )
  end
  let(:reference_genome) { create(:reference_genome) }

  # A receptacle at the index and position, with one sample with the fields
  def receptacle(index, position, supplier_sample_name: 'Supplier sample',
                 **fields)
    pointer = "/labware/0/receptacles/#{index}"
    sample = ApiOperation::Reception::Payload::PayloadSample.new(
      uuid: SecureRandom.uuid, study_uuid: SecureRandom.uuid,
      sanger_sample_id: "SAMPLE-#{index}",
      supplier_sample_name: supplier_sample_name,
      fields: fields.stringify_keys, pointer: "#{pointer}/samples/0"
    )
    ApiOperation::Reception::Payload::PayloadReceptacle.new(
      position: position, uuid: SecureRandom.uuid, samples: [sample],
      pointer: pointer
    )
  end

  def pointer(index, field)
    "/labware/0/receptacles/#{index}/samples/0/#{field}"
  end

  context 'with samples without these fields' do
    let(:receptacles) { [receptacle(0, 'A1')] }

    it 'finds no errors' do
      expect(check.errors).to be_empty
    end

    it 'makes no queries' do
      receptacles
      expect(queries_in { check.errors }).to be_empty
    end
  end

  context 'with a supplier sample name of only spaces' do
    let(:receptacles) { [receptacle(0, 'A1', supplier_sample_name: '   ')] }

    it 'reports it, as a manifest makes no sample without a supplier name' do
      expect(check.errors).to eq(
        [{ pointer: pointer(0, 'supplier_sample_name'),
           detail: 'supplier_sample_name is blank' }]
      )
    end
  end

  context 'with a Bioscan supplier name of only spaces' do
    let(:receptacles) do
      [receptacle(0, 'A1', bioscan_supplier_name: '  ')]
    end

    it 'reports it, as the sample gets it' do
      expect(check.errors).to eq(
        [{ pointer: pointer(0, 'bioscan_supplier_name'),
           detail: 'bioscan_supplier_name is blank' }]
      )
    end
  end

  context 'with a blank supplier sample name and a Bioscan supplier name' do
    let(:receptacles) do
      [receptacle(0, 'A1', supplier_sample_name: ' ',
                           bioscan_supplier_name: 'B1')]
    end

    it 'finds no errors, as the sample gets the Bioscan supplier name' do
      expect(check.errors).to be_empty
    end
  end

  context 'with a supplier sample name of only non-breaking spaces' do
    let(:receptacles) do
      [receptacle(0, 'A1', supplier_sample_name: "\u00A0\u00A0")]
    end

    it 'reports it as blank' do
      expect(check.errors).to eq(
        [{ pointer: pointer(0, 'supplier_sample_name'),
           detail: 'supplier_sample_name is blank' }]
      )
    end
  end

  context 'with a blank supplier name on a sample in two receptacles' do
    let(:first) { receptacle(0, 'A1', supplier_sample_name: ' ') }
    let(:receptacles) do
      sample = first.samples.first
      [first,
       first.with(position: 'B1', pointer: '/labware/0/receptacles/1',
                  samples: [sample.with(
                    pointer: '/labware/0/receptacles/1/samples/0'
                  )])]
    end

    it 'reports it once, at its first entry' do
      expect(check.errors.pluck(:pointer))
        .to eq([pointer(0, 'supplier_sample_name')])
    end
  end

  context 'with an existing reference genome, in another case' do
    let(:receptacles) do
      [receptacle(0, 'A1', reference_genome: reference_genome.name.upcase)]
    end

    it 'finds no errors' do
      expect(check.errors).to be_empty
    end
  end

  context 'with a reference genome that does not exist, named twice' do
    let(:receptacles) do
      [receptacle(0, 'A1', reference_genome: 'Unknown'),
       receptacle(1, 'B1', reference_genome: 'Unknown')]
    end

    it 'reports it once, at its first sample' do
      expect(check.errors).to eq(
        [{ pointer: pointer(0, 'reference_genome'),
           detail: 'No reference genome named Unknown (used by 2 samples)' }]
      )
    end
  end

  context 'with several reference genomes' do
    let(:receptacles) do
      [receptacle(0, 'A1', reference_genome: reference_genome.name),
       receptacle(1, 'B1', reference_genome: 'Unknown')]
    end

    # Built first, so creating the reference genome isn't counted
    before { receptacles }

    it 'looks them up in one query' do
      expect(queries_in { check.errors }.size).to eq(1)
    end
  end

  context 'with the same control type in both fields' do
    let(:receptacles) do
      [receptacle(0, 'A1', supplier_sample_name: 'CONTROL_1',
                           control_type: 'pcr positive',
                           bioscan_control_type: 'pcr positive')]
    end

    it 'finds no errors' do
      expect(check.errors).to be_empty
    end
  end

  context 'with different control types in the two fields' do
    let(:receptacles) do
      [receptacle(0, 'A1', supplier_sample_name: 'CONTROL_1',
                           control_type: 'positive',
                           bioscan_control_type: 'pcr positive')]
    end

    it 'reports the Bioscan field' do
      expect(check.errors).to eq(
        [{ pointer: pointer(0, 'bioscan_control_type'),
           detail: 'bioscan_control_type (pcr positive) differs from ' \
                   'control_type (positive)' }]
      )
    end
  end

  # The manifest's Bioscan control naming and well conventions are left to
  # Sapio
  context 'with Bioscan controls named and placed against the manifest' do
    let(:receptacles) do
      [receptacle(0, 'A1', supplier_sample_name: 'Supplier sample',
                           bioscan_control_type: 'pcr positive'),
       receptacle(1, 'H12', supplier_sample_name: 'CONTROL_1',
                            bioscan_control_type: 'pcr negative'),
       receptacle(2, 'B1', supplier_sample_name: 'CONTROL_2',
                           bioscan_control_type: 'lysate negative')]
    end

    it 'finds no errors' do
      expect(check.errors).to be_empty
    end
  end

  # The SQL queries the block runs
  def queries_in(&)
    queries = []
    count = ->(*, payload) { queries << payload[:sql] }
    ActiveSupport::Notifications.subscribed(count, 'sql.active_record', &)
    queries
  end
end
