# frozen_string_literal: true

require 'rails_helper'
require 'shared_contexts/sapio_reception_shared_context'

# Sapio reception from end to end, as from library plate manifests. How
# these specs work: spec/shared_contexts/sapio_reception_shared_context.rb
describe 'Sapio reception of library plates',
         :sapio_operations_endpoint_enabled, :sapio_reception_enabled do
  include_context 'with Sapio reception'

  # As from a library plate manifest: a plate of libraries, each with an i7
  # and an i5 oligo and a library type
  context 'with a plate of libraries with i7 and i5 oligos' do
    let(:library_type) { create(:library_type) }
    let(:payload_libraries_by_well) do
      { 'A1' => sample('SAPIO-1-1', i7: 'ACGTACGT', i5: 'TTGGCCAA',
                                    library_type: library_type.name),
        'B1' => sample('SAPIO-1-2', i7: 'CATGCATG', i5: 'AACCGGTT',
                                    library_type: library_type.name),
        'C1' => sample('SAPIO-1-3', i7: 'GTCAGTCA', i5: 'GGAATTCC',
                                    library_type: library_type.name) }
    end
    let!(:operation) do
      post_and_process(reception_request(plate('SAPIO-PLATE-1',
                                               payload_libraries_by_well)))
    end
    let(:received_plate) { Barcode.find_by!(barcode: 'SAPIO-PLATE-1').asset }

    it 'completes the reception' do
      expect(operation.reload.status).to eq('reception_completed')
    end

    # A library plate manifest's plate is a Stock Plate unless the manifest
    # chooses another purpose, such as Library Stock Plate
    it 'creates a 96-well Library Stock Plate' do
      expect(received_plate).to have_attributes(
        class: Plate, size: 96,
        purpose: have_attributes(name: 'Library Stock Plate')
      )
    end

    it 'puts each library in its well, with its oligos as tags' do
      expect(received_plate.wells.flat_map(&:aliquots).map do |aliquot|
        [aliquot.receptacle.map_description, aliquot.sample.sanger_sample_id,
         aliquot.tag.oligo, aliquot.tag2.oligo]
      end).to match_array(payload_libraries_by_well.map do |well, library|
        [well, library[:sanger_sample_id], library[:i7], library[:i5]]
      end)
    end

    it 'gives each aliquot the library type and its well as library' do
      expect(received_plate.wells.flat_map(&:aliquots).map do |aliquot|
        [aliquot.library_type, aliquot.library_id == aliquot.receptacle_id]
      end).to eq([[library_type.name, true]] * payload_libraries_by_well.size)
    end
  end

  # As from a library plate manifest: a plate of single-index libraries,
  # each with an i7 oligo only, and a library type
  context 'with a plate of libraries with i7 oligos only' do
    let(:library_type) { create(:library_type) }
    let(:payload_libraries_by_well) do
      { 'A1' => sample('SAPIO-1-1', i7: 'ACGTACGT',
                                    library_type: library_type.name),
        'B1' => sample('SAPIO-1-2', i7: 'CATGCATG',
                                    library_type: library_type.name) }
    end
    let!(:operation) do
      post_and_process(reception_request(plate('SAPIO-PLATE-1',
                                               payload_libraries_by_well)))
    end
    let(:received_plate) { Barcode.find_by!(barcode: 'SAPIO-PLATE-1').asset }

    it 'completes the reception' do
      expect(operation.reload.status).to eq('reception_completed')
    end

    it 'puts each library in its well, with its tag and no tag 2' do
      expect(received_plate.wells.flat_map(&:aliquots).map do |aliquot|
        [aliquot.receptacle.map_description, aliquot.sample.sanger_sample_id,
         aliquot.tag.oligo, aliquot.tag2_id]
      end).to match_array(payload_libraries_by_well.map do |well, library|
        [well, library[:sanger_sample_id], library[:i7], -1]
      end)
    end
  end
end
