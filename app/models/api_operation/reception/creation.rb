# frozen_string_literal: true

# Creates the payload's new labware, with its samples, once reconciliation
# and validation have found nothing wrong. ApiOperation::Reception runs it
# inside the coordinator's transaction, so what it creates commits with the
# operation's status, or not at all. Records are saved so that their models'
# validations and callbacks run.
#
# It creates the labware (LabwareFactory), then the samples (SampleFactory),
# then puts the samples into the labware as aliquots (AliquotFactory), and
# records the volumes and concentrations the samples give on their wells and
# tubes (QcFactory). The samples' studies are looked up once, for both
# samples and aliquots.
#
# A sample its model rejects is a problem with the payload: creation stops
# before the aliquots and returns the samples' problems, and the coordinator
# undoes what was created (ApiOperation::CoordinatorJob#call_task). Any other
# record its model rejects raises, which rolls everything back.
class ApiOperation::Reception::Creation
  # @param new_labware [Array<ApiOperation::Reception::Payload::
  #   PayloadLabware>] the payload labware Sequencescape doesn't have
  # @param api_operation [ApiOperation] the operation being received
  def initialize(new_labware, api_operation)
    @new_labware = new_labware
    @api_operation = api_operation
  end

  # Creates the new labware and its samples.
  #
  # @return [Array<Hash>] the problems of the samples their models rejected,
  #   each with a :pointer and a :detail; empty if everything was created
  def call
    labware = LabwareFactory.new(@new_labware).call
    sample_factory = SampleFactory.new(@new_labware, studies)
    samples = sample_factory.call
    return sample_factory.errors if sample_factory.errors.any?

    AliquotFactory.new(labware, samples, studies).call
    QcFactory.new(labware, @api_operation).call
    []
  end

  private

  # The new samples' studies by UUID (both in lower case), looked up once
  def studies
    @studies ||= begin
      uuids = @new_labware.flat_map(&:receptacles).flat_map(&:samples)
        .map(&:study_uuid).uniq
      Study.with_uuid(uuids).includes(:uuid_object).index_by(&:uuid)
    end
  end
end
