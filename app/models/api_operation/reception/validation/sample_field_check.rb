# frozen_string_literal: true

# Checks the sample fields of the new labware's samples that name a record
# or depend on another field. As the sample manifest's specialised field
# does, reference_genome names an existing reference genome
# (ReferenceGenome), ignoring case. An unknown name is reported once, at the
# first sample that uses it, with how many do; the names are looked up in
# one query.
#
# Also as a manifest upload does: the supplier name the sample gets isn't
# blank (only whitespace, which the schema's minLength allows), as a
# manifest makes no sample for a row without one
# (SampleManifestExcel::Upload::Row#empty?). A sample in more than one
# receptacle is reported once.
#
# A rule the manifest doesn't have, as one of its columns can't contradict
# another: control_type and bioscan_control_type are the same when a sample
# gives both.
#
# Unlike the manifest (BioscanControlType), the Bioscan controls' naming and
# well conventions aren't checked: a supplier name beginning with CONTROL_,
# and which controls are in H12. They are left to Sapio, where the samples
# are created.
class ApiOperation::Reception::Validation::SampleFieldCheck <
      ApiOperation::Reception::Validation::Check
  # (see ApiOperation::Reception::Validation::Check#errors)
  def errors
    @errors ||=
      blank_supplier_name_errors + reference_genome_errors +
      control_type_errors
  end

  private

  def blank_supplier_name_errors
    input.new_samples.uniq(&:uuid).filter_map do |sample|
      next if sample.supplier_name.present?

      field = sample.supplier_name_field
      error("#{sample.pointer}/#{field}", "#{field} is blank")
    end
  end

  def reference_genome_errors
    by_name = samples_by_name('reference_genome')
    return [] if by_name.empty?

    known = ::ReferenceGenome.where(name: by_name.keys).pluck(:name)
      .to_set(&:downcase)
    by_name.filter_map do |name, samples|
      next if known.include?(name.downcase)

      error("#{samples.first.pointer}/reference_genome",
            "No reference genome named #{name} (#{used_by(samples)})")
    end
  end

  # An error for each sample whose two control type fields differ
  def control_type_errors
    input.new_samples.filter_map do |sample|
      type, bioscan =
        sample.fields.values_at('control_type', 'bioscan_control_type')
      next unless type && bioscan && type != bioscan

      error("#{sample.pointer}/bioscan_control_type",
            "bioscan_control_type (#{bioscan}) differs from " \
            "control_type (#{type})")
    end
  end
end
