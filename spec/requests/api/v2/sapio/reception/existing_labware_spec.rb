# frozen_string_literal: true

require 'rails_helper'
require 'shared_contexts/sapio_reception_shared_context'

# Sapio reception from end to end, for labware Sequencescape already has: it
# is matched, and left as it is with its samples (ADR 074). How these specs
# work: spec/shared_contexts/sapio_reception_shared_context.rb
describe 'Sapio reception of existing labware',
         :sapio_operations_endpoint_enabled, :sapio_reception_enabled do
  include_context 'with Sapio reception'

  # The plate a first request received
  let(:payload_samples_by_well) do
    { 'A1' => sample('SAPIO-1-1'), 'B1' => sample('SAPIO-1-2') }
  end
  let(:received_plate) { Barcode.find_by!(barcode: 'SAPIO-PLATE-1').asset }
  let(:samples) do
    Sample.where(sanger_sample_id: %w[SAPIO-1-1 SAPIO-1-2])
      .includes(:sample_metadata)
  end

  before do
    post_and_process(reception_request(plate('SAPIO-PLATE-1',
                                             payload_samples_by_well)))
  end

  # Sends the plate again, in a new request, with the samples by well
  def send_again(samples_by_well)
    post_and_process(reception_request(plate('SAPIO-PLATE-1',
                                             samples_by_well)))
  end

  # The plate, received with tags, is sent again: the same tags match, and
  # other tags for A1 are a conflict. The context gives the samples
  # (payload_samples_by_well) and other tags for A1 (other_tags).
  shared_examples 'tagged labware sent again' do
    it 'completes the reception with the same tags, creating nothing' do
      aliquots = Aliquot.count
      operation = send_again(payload_samples_by_well)
      expect([operation.reload.status, Aliquot.count])
        .to eq(['reception_completed', aliquots])
    end

    it 'fails the reception with other tags, at the well' do
      a1 = payload_samples_by_well['A1'].merge(other_tags)
      operation = send_again(payload_samples_by_well.merge('A1' => a1))
      expect(operation.reload.error_details).to eq(
        'task' => 'reception',
        'errors' => [{ 'pointer' => '/labware/0/receptacles/0',
                       'detail' => 'well A1 of SAPIO-PLATE-1 has different ' \
                                   'tags in Sequencescape' }]
      )
    end
  end

  # Sapio sends the plate again with a new work order, with donor IDs that
  # have changed since
  context 'with the same labware in a new request' do
    let(:payload_samples_again) do
      payload_samples_by_well.transform_values do |payload_sample|
        payload_sample.merge(donor_id: "New #{payload_sample[:donor_id]}")
      end
    end
    let!(:operation) do
      post_and_process(reception_request(plate('SAPIO-PLATE-1',
                                               payload_samples_again)))
    end

    it 'completes the reception' do
      expect(operation.reload.status).to eq('reception_completed')
    end

    it 'creates no labware, samples or aliquots' do
      expect([Labware.count, Sample.count, Aliquot.count]).to eq([1, 2, 2])
    end

    it 'leaves the samples as they were' do
      expect(samples.map { it.sample_metadata.donor_id })
        .to contain_exactly('Donor SAPIO-1-1', 'Donor SAPIO-1-2')
    end
  end

  context 'with i7 and i5 oligos' do
    let(:payload_samples_by_well) do
      { 'A1' => sample('SAPIO-1-1', i7: 'ACGTACGT', i5: 'TTGGCCAA'),
        'B1' => sample('SAPIO-1-2', i7: 'CATGCATG', i5: 'AACCGGTT') }
    end
    let(:other_tags) { { i7: 'GTCAGTCA' } }

    it_behaves_like 'tagged labware sent again'
  end

  context 'with tags from a tag group' do
    let(:tag_group) { create(:tag_group_with_tags, tag_count: 3) }
    let(:payload_samples_by_well) do
      { 'A1' => sample('SAPIO-1-1', tag_group: tag_group.name, tag_index: 1),
        'B1' => sample('SAPIO-1-2', tag_group: tag_group.name, tag_index: 2) }
    end
    let(:other_tags) { { tag_index: 3 } }

    it_behaves_like 'tagged labware sent again'
  end

  # A Chromium library has an aliquot for each tag of its kit well
  context 'with Chromium tags' do
    let(:tag_set) do
      chromium = ApiOperation::Reception::Tags::Chromium
      tag_group =
        create(:tag_group_with_tags,
               tag_count: 3 * chromium::TAGS_PER_WELL,
               adapter_type: create(:adapter_type, name: 'Chromium'))
      create(:tag_set, tag_group: tag_group, tag2_group: nil)
    end
    let(:payload_samples_by_well) do
      { 'A1' => sample('SAPIO-1-1', chromium_tag_group: tag_set.name,
                                    chromium_tag_well: 'A1'),
        'B1' => sample('SAPIO-1-2', chromium_tag_group: tag_set.name,
                                    chromium_tag_well: 'B1') }
    end
    let(:other_tags) { { chromium_tag_well: 'C1' } }

    it_behaves_like 'tagged labware sent again'
  end

  context 'with a dual index tag set' do
    let(:tag_set) do
      create(:tag_set, tag_group: create(:tag_group_with_tags, tag_count: 3),
                       tag2_group: create(:tag_group_with_tags, tag_count: 3))
    end
    let(:payload_samples_by_well) do
      { 'A1' => sample('SAPIO-1-1', dual_index_tag_set: tag_set.name,
                                    dual_index_tag_well: 'A1'),
        'B1' => sample('SAPIO-1-2', dual_index_tag_set: tag_set.name,
                                    dual_index_tag_well: 'B1') }
    end
    let(:other_tags) { { dual_index_tag_well: 'C1' } }

    it_behaves_like 'tagged labware sent again'
  end

  # Sequencescape keeps the Bioscan supplier name, which the request gives
  # beside the supplier sample name
  context 'with Bioscan samples sent again' do
    let(:payload_samples_by_well) do
      { 'A1' => sample('SAPIO-1-1', bioscan_supplier_name: 'BIOSCAN-1'),
        'B1' => sample('SAPIO-1-2', bioscan_supplier_name: 'BIOSCAN-2') }
    end

    it 'completes the reception, comparing the names the samples get' do
      expect(send_again(payload_samples_by_well).reload.status)
        .to eq('reception_completed')
    end
  end

  context 'with known and new labware in one request' do
    # The known plate's aliquots, from the first request
    let!(:known_aliquot_ids) { Aliquot.order(:id).ids }
    let!(:operation) do
      post_and_process(
        reception_request(plate('SAPIO-PLATE-1', payload_samples_by_well),
                          tube('SAPIO-TUBE-1', sample('SAPIO-2-1')))
      )
    end

    it 'completes the reception' do
      expect(operation.reload.status).to eq('reception_completed')
    end

    it 'creates the new labware, with its sample' do
      new_tube = Barcode.find_by!(barcode: 'SAPIO-TUBE-1').asset
      expect(new_tube.aliquots.map { it.sample.sanger_sample_id })
        .to eq(['SAPIO-2-1'])
    end

    it 'leaves the known labware as it was' do
      aliquot_ids = received_plate.wells.flat_map(&:aliquot_ids)
      expect([Labware.count, aliquot_ids.sort]).to eq([2, known_aliquot_ids])
    end
  end
end
