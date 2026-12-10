# frozen_string_literal: true

require 'rails_helper'

RSpec.describe ApiOperation::Reception::Validation::TagCheck do
  subject(:check) { described_class.new(input) }

  let(:input) do
    ApiOperation::Reception::Validation::Input.new(
      payload_labware: [], new_labware: [], new_samples: samples
    )
  end

  # A sample in the receptacle at the index, with the tag fields
  def sample(index, **fields)
    ApiOperation::Reception::Payload::PayloadSample.new(
      uuid: SecureRandom.uuid, study_uuid: SecureRandom.uuid,
      sanger_sample_id: "SAMPLE-#{index}",
      supplier_sample_name: "Supplier sample #{index}",
      fields: fields.stringify_keys,
      pointer: "/labware/0/receptacles/#{index}/samples/0"
    )
  end

  # A sample entry in a receptacle, with tag fields
  def entry(receptacle, index, uuid: SecureRandom.uuid, **fields)
    ApiOperation::Reception::Payload::PayloadSample.new(
      uuid: uuid, study_uuid: SecureRandom.uuid,
      sanger_sample_id: "SAMPLE-#{receptacle}-#{index}",
      supplier_sample_name: 'Supplier sample',
      fields: fields.stringify_keys,
      pointer: "/labware/0/receptacles/#{receptacle}/samples/#{index}"
    )
  end

  # A plate with a well for each list of samples, A1 onwards
  def plate_with(*samples_by_well)
    receptacles =
      samples_by_well.each_with_index.map do |well_samples, index|
        ApiOperation::Reception::Payload::PayloadReceptacle.new(
          position: "#{('A'..'H').to_a[index]}1", uuid: SecureRandom.uuid,
          samples: well_samples, pointer: "/labware/0/receptacles/#{index}"
        )
      end
    ApiOperation::Reception::Payload::PayloadLabware.new(
      uuid: SecureRandom.uuid, barcode: 'PLATE-1', type: 'plate96',
      receptacles: receptacles, pointer: '/labware/0'
    )
  end

  context 'with samples without tags' do
    let(:samples) { [sample(0), sample(1)] }

    it 'finds no errors' do
      expect(check.errors).to be_empty
    end
  end

  context 'with samples that give their tags one way' do
    let(:samples) do
      [sample(0, i7: 'ACGT', i5: 'TTGA'), sample(1, i7: 'GGCC')]
    end

    it 'finds no errors' do
      expect(check.errors).to be_empty
    end
  end

  # The fields schema version 1 has for tags by tag group and index, dual
  # index tag set and well, and Chromium tag set and well
  describe 'fields of tags given other than as oligos' do
    let(:samples) { [] }
    let(:rejected_fields) { ApiOperation::Reception::Tags::REJECTED_FIELDS }
    let(:labware) do
      [plate_with([entry(0, 0, **rejected_fields.to_h { [it.to_sym, 'A1'] })])]
    end
    let(:pointer) { '/labware/0/receptacles/0/samples/0' }

    context 'with new labware' do
      let(:input) do
        ApiOperation::Reception::Validation::Input.build(labware, labware)
      end

      it 'reports each field' do
        expect(check.errors).to eq(
          rejected_fields.map do |field|
            { pointer: "#{pointer}/#{field}",
              detail: "#{field} is not accepted: tags are given as i7 and " \
                      'i5 oligos' }
          end
        )
      end
    end

    context 'with known labware' do
      let(:input) do
        ApiOperation::Reception::Validation::Input.build(labware, [])
      end

      it 'reports each field too' do
        expect(check.errors.pluck(:pointer))
          .to eq(rejected_fields.map { "#{pointer}/#{it}" })
      end
    end
  end

  context 'with a sample whose scheme finds a problem' do
    let(:samples) { [sample(0, i7: 'ACGX')] }

    it 'reports it' do
      expect(check.errors.sole[:pointer])
        .to eq('/labware/0/receptacles/0/samples/0/i7')
    end
  end

  describe 'tag clashes' do
    let(:input) do
      ApiOperation::Reception::Validation::Input.build(labware, labware)
    end
    let(:samples) { [] }

    # Tags belong to the aliquot, and are compared within a receptacle
    context 'with a sample in two receptacles' do
      let(:uuid) { SecureRandom.uuid }

      context 'with different tags' do
        let(:labware) do
          [plate_with([entry(0, 0, uuid: uuid, i7: 'ACGT')],
                      [entry(1, 0, uuid: uuid, i7: 'TTTT')])]
        end

        it 'finds no errors' do
          expect(check.errors).to be_empty
        end
      end

      context 'with the same tags' do
        let(:labware) do
          [plate_with([entry(0, 0, uuid: uuid, i7: 'ACGT')],
                      [entry(1, 0, uuid: uuid, i7: 'ACGT')])]
        end

        it 'finds no errors' do
          expect(check.errors).to be_empty
        end
      end
    end

    context 'with different tags in a receptacle' do
      let(:labware) do
        [plate_with([entry(0, 0, i7: 'ACGT', i5: 'TTGA'),
                     entry(0, 1, i7: 'ACGT', i5: 'GGCC')])]
      end

      it 'finds no errors' do
        expect(check.errors).to be_empty
      end
    end

    context 'with the same tags in a receptacle, in another case' do
      let(:labware) do
        [plate_with([entry(0, 0, i7: 'ACGT', i5: 'TTGA'),
                     entry(0, 1, i7: 'acgt', i5: 'ttga')])]
      end

      it 'reports the clash at the receptacle, naming the samples' do
        expect(check.errors).to eq(
          [{ pointer: '/labware/0/receptacles/0',
             detail: 'The same tags (i7 ACGT, i5 TTGA) are given for ' \
                     '/labware/0/receptacles/0/samples/0 and ' \
                     '/labware/0/receptacles/0/samples/1' }]
        )
      end
    end

    context 'with the same i7 oligo, without i5, in a receptacle' do
      let(:labware) do
        [plate_with([entry(0, 0, i7: 'ACGT'), entry(0, 1, i7: 'ACGT')])]
      end

      it 'names only the i7 in the clash' do
        expect(check.errors.sole[:detail])
          .to start_with('The same tags (i7 ACGT) are given for')
      end
    end

    context 'with the same tags in different receptacles' do
      let(:labware) do
        [plate_with([entry(0, 0, i7: 'ACGT')], [entry(1, 0, i7: 'ACGT')])]
      end

      it 'finds no errors' do
        expect(check.errors).to be_empty
      end
    end

    context 'with the same oligo as an i7 and as an i5' do
      let(:labware) do
        [plate_with([entry(0, 0, i7: 'ACGT'), entry(0, 1, i5: 'ACGT')])]
      end

      it 'finds no errors' do
        expect(check.errors).to be_empty
      end
    end

    context 'with untagged samples in a receptacle' do
      let(:labware) { [plate_with([entry(0, 0), entry(0, 1)])] }

      it 'finds no errors, as they are a pool' do
        expect(check.errors).to be_empty
      end
    end

    context 'with tagged and untagged samples in a receptacle' do
      let(:labware) do
        [plate_with([entry(0, 0, i7: 'ACGT'), entry(0, 1)])]
      end

      it 'finds no errors' do
        expect(check.errors).to be_empty
      end
    end

    context 'with a sample in a receptacle twice, with different tags' do
      let(:uuid) { SecureRandom.uuid }
      let(:labware) do
        [plate_with([entry(0, 0, uuid: uuid, i7: 'ACGT'),
                     entry(0, 1, uuid: uuid, i7: 'TTGA')])]
      end

      it 'finds no errors' do
        expect(check.errors).to be_empty
      end
    end

    context 'with a receptacle with a tag problem' do
      let(:labware) do
        [plate_with([entry(0, 0, i7: 'ACGX'),
                     entry(0, 1, i7: 'ACGT'), entry(0, 2, i7: 'ACGT')])]
      end

      it 'reports only the tag problem' do
        expect(check.errors.sole[:pointer])
          .to eq('/labware/0/receptacles/0/samples/0/i7')
      end
    end
  end
end
