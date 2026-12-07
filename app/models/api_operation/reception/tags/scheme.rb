# frozen_string_literal: true

# A way a payload sample can give its tags, by a set of fields (FIELDS),
# named NAME in messages. A scheme is given the samples that give their tags
# its way, and the Input, and checks them. Schemes without rules of their own
# find no problems. For each sample, a scheme also gives the oligos of its
# aliquots' tags, to compare tags (Validation::TagCheck).
class ApiOperation::Reception::Tags::Scheme
  # @param samples [Array<ApiOperation::Reception::Payload::PayloadSample>]
  #   the samples that give their tags this way
  # @param input [ApiOperation::Reception::Validation::Input] what the
  #   validation looks at, for rules about a sample's receptacle
  def initialize(samples, input)
    @samples = samples
    @input = input
  end

  # @return [Array<Hash>] the problems, each with a :pointer and a :detail
  def errors
    []
  end

  # The oligos of the aliquots the sample's tags give, for comparing tags:
  # an [i7, i5] pair for each aliquot, with nil for a tag it doesn't have.
  # Only for a sample whose tags passed this scheme's checks.
  #
  # @param sample [ApiOperation::Reception::Payload::PayloadSample]
  # @return [Array<Array(String, String)>] the oligo pairs
  def oligos(sample)
    raise NotImplementedError, "#{self.class} must define oligos"
  end

  private

  attr_reader :samples, :input

  def error(pointer, detail)
    { pointer:, detail: }
  end
end
