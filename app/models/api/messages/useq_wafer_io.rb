# frozen_string_literal: true
# Generates warehouse messages describing a Ultima Genomics Wafer. While wafers are not
# modeled directly in Sequencescape they can be approximated by a sequencing
# Wafers are equivalent to a flowcell in other sequencing platforms hence much of the code is similar to FlowcellIo
# {Batch}
class Api::Messages::UseqWaferIo < Api::Base
  self.includes = {
    requests: [
      {
        target_asset: {
          aliquots: [
            :library,
            { tag: :tag_group, sample: :uuid_object, study: :uuid_object, project: :uuid_object }
          ]
        }
      },
      :lab_events,
      :batch_request,
      :request_metadata
    ]
  }

  # The following modules add methods onto the relevant models, which are used below in generation of the
  # useq wafer MLWH message.
  # Included in UltimaSequencingRequest model
  module LaneExtensions
    def self.included(base) # rubocop:todo Metrics/MethodLength
      base.class_eval do
        # Lot numbers for opentron and amp
        # Matching descriptors from config/default_records/descriptors/003_ultima_descriptors.yml
        def otr_carrier_lot_number
          detect_descriptor('OTR carrier Lot #')
        end

        def otr_carrier_expiry
          detect_descriptor('OTR carrier expiry')
        end

        def otr_reaction_mix_7_lot_number
          detect_descriptor('Reaction Mix 7 Lot #')
        end

        def otr_reaction_mix_7_expiry
          detect_descriptor('Reaction Mix 7 expiry')
        end

        def otr_nfw_lot_number
          detect_descriptor('NFW Lot #')
        end

        def otr_nfw_expiry
          detect_descriptor('NFW expiry')
        end

        def otr_oil_lot_number
          detect_descriptor('Oil Lot #')
        end

        def otr_oil_expiry
          detect_descriptor('Oil expiry')
        end

        def otr_pipette_carousel
          detect_descriptor('Pipette carousel')
        end

        def otr_instrument_name
          detect_descriptor('Opentrons Inst. Name')
        end

        def amp_assign_control_bead_tube
          detect_descriptor('Assign Control Bead Tube')
        end

        def amp_instrument_name
          detect_descriptor('UG AMP Inst. Name')
        end
      end
    end
  end

  # Included in Aliquot model
  module AliquotExtensions
    # Finds the first Ultima sequencing request associated with this aliquot's receptacle.
    # If there are multiple sequencing requests, the first one found is returned. This is
    # sufficient because the result is only used to find the UltimaConversionRequest, which
    # is expected to be unique for a given aliquot.
    #
    # The receptacle is either the lane (the target of the sequencing request, as in the
    # warehouse message) or the source tube (as in the sample sheet):
    # - Warehouse message: the aliquot is in the lane, and the sequencing request is
    #   attached via +receptacle.requests_as_target+.
    # - Sample sheet: the aliquot is in the multiplexed library tube, and the sequencing
    #   request is attached via +receptacle.requests_as_source+.
    # @return [UltimaSequencingRequest, nil] the first matching request, if any
    def first_ultima_sequencing_request
      @first_ultima_sequencing_request ||=
        (receptacle.requests_as_target.to_a + receptacle.requests_as_source.to_a).grep(UltimaSequencingRequest).first
    end

    # @return [Boolean] whether the sequencing request is a UG200 request (otherwise UG100)
    def ultima_ug200?
      first_ultima_sequencing_request.is_a?(UltimaUG200SequencingRequest)
    end

    def ultima_application
      return if first_ultima_sequencing_request.nil?

      @ultima_application ||= nearest_ultima_conversion_request&.ultima_application
    end

    def ultima_preset
      return if ultima_application.nil?

      ultima_ug200? ? ultima_application&.ug200_preset : ultima_application&.ug100_preset
    end

    # @return [String] the preset's application type, or 'native' if there is no preset
    def ultima_application_type
      ultima_preset&.application_type || 'native'
    end

    def uga_primer
      return if ultima_application.nil?

      ultima_application.uga_primer.name
    end

    def ugb_primer
      return if ultima_application.nil?

      ultima_application.ugb_primer.name
    end

    # Finds the closest ancestor conversion request for an aliquot.
    # Searches parent labware one level at a time so nearer requests take precedence.
    # @return [UltimaConversionRequest, nil] the closest matching request, if any
    def nearest_ultima_conversion_request
      return @nearest_ultima_conversion_request if defined?(@nearest_ultima_conversion_request)

      @nearest_ultima_conversion_request = find_nearest_ultima_conversion_request
    end

    # rubocop:disable-next Style/SafeNavigationChainLength
    def illumina_tagged_wells
      @illumina_tagged_wells ||=
        begin
          # UltimaConversionRequest refers to the plate with the Ultima tags - so we need to check
          # from transfer_request - parent plate to get the plate with the Illumina tags
          conversion_request = nearest_ultima_conversion_request
          conversion_request&.asset&.transfer_requests_as_target&.flat_map(&:asset) || []
        end
    end

    # Aliquots in the converted wells belonging to this sample.
    def converted_illumina_aliquots
      @converted_illumina_aliquots ||=
        illumina_tagged_wells.flat_map(&:aliquots).select { |al| al.sample_id == sample_id }
    end

    def converted_illumina_tag_sequence
      return nil if converted_illumina_aliquots.empty?

      converted_illumina_aliquots.filter_map { |al| al.tag&.oligo }.first
    end

    def converted_illumina_tag2_sequence
      return nil if converted_illumina_aliquots.empty?

      converted_illumina_aliquots.filter_map { |al| al.tag2&.oligo }.first
    end

    private

    def find_nearest_ultima_conversion_request
      # Finds the conversion request that produced this aliquot's library.
      #
      # The sequencing request's asset is the multiplexed (MX) tube. Its incoming transfer
      # requests are the multiplexing requests, which point at the receptacles (e.g. plate wells)
      # that were pooled into the tube. Those wells may in turn be the target of further transfer
      # requests (e.g. from the conversion stock plate), and so on up the chain.
      #
      # Each pass of the loop moves one transfer level further up from the MX tube:
      # 1. +frontier+ holds the receptacles reached so far (initially just the MX tube).
      # 2. Their source receptacles (+upstream_assets+) are looked up, excluding any already
      #    visited, which also guards against cycles.
      # 3. Aliquots of this sample in those sources are checked for an UltimaConversionRequest.
      # 4. If none is found, the sources become the new frontier and the walk continues.
      #
      # Searching level by level means the nearest conversion request takes precedence.
      # Returns nil if there is no sequencing request or no conversion request upstream.
      return unless (mx_receptacle = first_ultima_sequencing_request&.asset)

      visited = Set[mx_receptacle.id]
      frontier = [mx_receptacle]
      until frontier.empty?
        frontier = unvisited_upstream_receptacles(frontier, visited)
        conversion_request = conversion_request_in_receptacles(frontier.map(&:id))
        return conversion_request if conversion_request

        visited.merge(frontier.map(&:id))
      end
      nil
    end

    def unvisited_upstream_receptacles(receptacles, visited)
      receptacles.flat_map(&:upstream_assets).uniq.reject { |receptacle| visited.include?(receptacle.id) }
    end

    def conversion_request_in_receptacles(receptacle_ids)
      return if receptacle_ids.empty?

      Aliquot
        .where(receptacle_id: receptacle_ids, sample_id: sample_id)
        .includes(:request)
        .filter_map(&:request)
        .find { |request| request.is_a?(UltimaConversionRequest) }
    end
  end

  # Batch is the main / top-level model that contributes to the message sent to the MLWH.
  renders_model(::Batch)

  # The following section maps attributes on Sequencescape models to attributes in the json message that is passed to
  # the MLWH.
  # The following methods come from the Batch model or the relevant module above.
  map_attribute_to_json_attribute(:id, 'wafer_id')

  map_attribute_to_json_attribute(:updated_at)

  # The following methods come from the Request model or the relevant module above.
  # They are included in the MLWH message under 'lanes'.
  with_nested_has_many_association(:requests, as: :lanes) do
    map_attribute_to_json_attribute(:position, 'request_order')
    map_attribute_to_json_attribute(:mx_library, 'id_pool_lims')
    map_attribute_to_json_attribute(:lane_identifier, 'entity_id_lims')
    map_attribute_to_json_attribute(:otr_instrument_name)
    map_attribute_to_json_attribute(:amp_instrument_name)
    map_attribute_to_json_attribute(:otr_carrier_lot_number)
    map_attribute_to_json_attribute(:otr_carrier_expiry)
    map_attribute_to_json_attribute(:otr_reaction_mix_7_lot_number)
    map_attribute_to_json_attribute(:otr_reaction_mix_7_expiry)
    map_attribute_to_json_attribute(:otr_nfw_lot_number)
    map_attribute_to_json_attribute(:otr_nfw_expiry)
    map_attribute_to_json_attribute(:otr_oil_lot_number)
    map_attribute_to_json_attribute(:otr_oil_expiry)
    map_attribute_to_json_attribute(:otr_pipette_carousel)
    map_attribute_to_json_attribute(:amp_assign_control_bead_tube)
    map_attribute_to_json_attribute(:ot_recipe)
    map_attribute_to_json_attribute(:id_wafer_lims)
    map_attribute_to_json_attribute(:wafer_size)
    map_attribute_to_json_attribute(:requested_sequencer_type, 'requested_sequencer_type')

    # The following methods come from the Aliquot model or the relevant module above.
    # They are included in the MLWH message under 'samples'.
    with_nested_has_many_association(:lane_samples, as: :samples) do
      with_association(:tag) do
        map_attribute_to_json_attribute(:oligo, 'tag_sequence')
      end
      map_attribute_to_json_attribute(:library_type, 'pipeline_id_lims')
      with_association(:bait_library) { map_attribute_to_json_attribute(:name, 'bait_name') }
      map_attribute_to_json_attribute(:insert_size_from, 'requested_insert_size_from')
      map_attribute_to_json_attribute(:insert_size_to, 'requested_insert_size_to')
      with_association(:sample) { map_attribute_to_json_attribute(:uuid, 'sample_uuid') }
      with_association(:study) { map_attribute_to_json_attribute(:uuid, 'study_uuid') }
      with_association(:primer_panel) { map_attribute_to_json_attribute(:name, 'primer_panel') }
      with_association(:library) { map_attribute_to_json_attribute(:external_identifier, 'id_library_lims') }
      map_attribute_to_json_attribute(:aliquot_type, 'entity_type')
      map_attribute_to_json_attribute(:converted_illumina_tag_sequence)
      map_attribute_to_json_attribute(:converted_illumina_tag2_sequence)
      map_attribute_to_json_attribute(:ultima_application_type, 'application_type')
      map_attribute_to_json_attribute(:uga_primer)
      map_attribute_to_json_attribute(:ugb_primer)
    end
  end
end
