# frozen_string_literal: true

# Receives the labware and samples in an operation's payload: labware already
# in Sequencescape is matched and left unchanged, and the rest is validated
# and created. ApiOperation::CoordinatorJob runs it, in a transaction, when
# the y26_283_sapio_reception feature flag is on, and records the outcome.
#
# All problems are collected: known labware that isn't the same (conflicts),
# and problems with the payload's labware (validation). If there are none,
# the new labware and its samples are created
# (ApiOperation::Reception::Creation), which reports the samples their models
# reject; the coordinator then undoes what was created.
class ApiOperation::Reception < ApiOperation::Task
  # Receives the operation's labware and samples.
  #
  # @return [Array<Hash>] the errors, each with a :detail, and a :pointer
  #   when it is about something in the payload; empty if reception
  #   succeeded
  def call
    errors = reconciliation.errors + validation.errors
    return errors if errors.any?

    creation.call
  end

  private

  def creation
    ApiOperation::Reception::Creation.new(reconciliation.new_labware,
                                          api_operation)
  end

  def validation
    @validation ||=
      ApiOperation::Reception::Validation
        .new(payload.labware, reconciliation.new_labware)
  end

  def reconciliation
    @reconciliation ||=
      ApiOperation::Reception::Reconciliation.new(payload.labware)
  end

  def payload
    @payload ||= ApiOperation::Reception::Payload.new(api_operation.payload)
  end
end
