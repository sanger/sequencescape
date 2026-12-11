# frozen_string_literal: true

# Will construct submissions
# Currently VERY basic
class UatActions::TestSubmission < UatActions # rubocop:todo Metrics/ClassLength
  self.title = 'Test submission'

  # The description displays on the list of UAT actions to provide additional information
  self.description =
    'Generates a basic submission for supported pipelines. ' \
    'This may produce odd results for some pipelines.'
  self.category = :setup_and_test

  include UatActions::Shared::StudyHelper

  ERROR_SUBMISSION_TEMPLATE_DOES_NOT_EXIST = "Submission template '%s' does not exist."
  ERROR_PLATE_DOES_NOT_EXIST = 'Plate with barcode %s does not exist.'
  ERROR_PLATE_PURPOSE_DOES_NOT_EXIST = "Plate purpose '%s' does not exist."
  ERROR_LIBRARY_TYPE_DOES_NOT_EXIST = "Library type '%s' does not exist."
  ERROR_PRIMER_PANEL_DOES_NOT_EXIST = "Primer panel '%s' does not exist."
  ERROR_ULTIMA_APPLICATION_DOES_NOT_EXIST = "Ultima application '%s' does not exist."
  ERROR_STUDY_DOES_NOT_EXIST = "Study '%s' does not exist."
  ERROR_PROJECT_DOES_NOT_EXIST = "Project '%s' does not exist."

  # Form fields
  form_field :submission_template_name,
             :select,
             label: 'Submission Template',
             help: 'Select the submission template to use.',
             select_options: -> { compatible_submission_templates }
  form_field :plate_barcode,
             :text_field,
             label: 'Plate barcodes',
             help:
               'Add the plates which will form part of your submission, ' \
               'separated by spaces. The wells of all the plates go into ' \
               'one order. ' \
               'Leave blank to automatically generate compatible labware.'
  form_field :plate_purpose_name,
             :select,
             label: 'Plate Purpose',
             help:
               'Select the plate purpose to use when creating the plate. ' \
               'Leave blank to automatically use the most appropriate purpose. ' \
               'Not used if plate barcode is supplied.',
             select_options: -> { PlatePurpose.alphabetical.pluck(:name) },
             options: {
               include_blank: 'Using default purpose...'
             }
  form_field :library_type_name,
             :select,
             label: 'Library Type',
             help:
               'Select the library type to use when creating the requests. ' \
               'Leave blank to automatically use the first library type found. ' \
               'Useful where the same request type has multiple library types.',
             select_options: -> { LibraryType.alphabetical.pluck(:name) },
             options: {
               include_blank: 'Using default library type...'
             }
  form_field :primer_panel_name,
             :select,
             label: 'Primer Panel',
             help:
               'Select the primer panel to use when creating the requests. ' \
               'Leave blank if not applicable for your submission template choice. ' \
               'Currently only used in GBS and Heron pipelines.',
             select_options: -> { PrimerPanel.alphabetical.pluck(:name) },
             options: {
               include_blank: 'Primer panel selection...'
             }
  form_field :requested_flowcell_type,
             :select,
             label: 'Requested Flowcell Type',
             help:
               'Select the requested flowcell type for the submission. ' \
               'Leave blank if not applicable for your submission template choice. ' \
               'Currently only used in Aviti sequencing submissions.',
             select_options: -> { FlowcellType.alphabetical.pluck(:name) },
             options: {
               include_blank: 'Flowcell type selection...'
             }
  form_field :percent_phix_requested,
             :number_field,
             label: 'Percent PhiX Requested',
             help:
               'Enter the percentage of PhiX requested for the submission. ' \
               'Leave blank if not applicable for your submission template choice. ' \
               'Currently only used in Aviti sequencing submissions.',
             options: {
               minimum: 0,
               maximum: 100
             }
  form_field :ultima_application_name,
             :select,
             label: 'Ultima Application',
             help:
               'Select the Ultima application to use when creating the requests. ' \
               'Leave blank if not applicable for your submission template choice. ' \
               'Currently only used in Ultima conversion pipelines.',
             select_options: -> { UltimaApplication.alphabetical.pluck(:name) },
             options: {
               include_blank: 'Ultima application selection...'
             }
  form_field :study_name,
             :select,
             label: 'Study',
             help:
               'The study under which samples will be created. List includes all active studies. ' \
               'Leave blank to use the default study.',
             select_options: -> { Study.active.alphabetical.pluck(:name) },
             options: {
               include_blank: 'Study selection...'
             }
  form_field :project_name,
             :select,
             label: 'Project',
             help:
               'The project under which orders will be created. List includes all active projects. ' \
               'Leave blank to use the default project.',
             select_options: -> { Project.active.alphabetical.pluck(:name) },
             options: {
               include_blank: 'Order Project selection...'
             }
  form_field :number_of_wells_with_samples,
             :number_field,
             label: 'Number of wells with samples',
             help:
               'Use this option to create a partial plate of samples. Enter ' \
               'the number of wells with samples. ' \
               'Leave blank to use all wells.',
             options: {
               minimum: 1
             }
  form_field :number_of_samples_in_each_well,
             :number_field,
             label: 'Number of samples per occupied well',
             help:
               'Use this option to create wells containing a pool of multiple samples. Enter ' \
               'the number of samples per well. All occupied wells will have this number of samples.' \
               'Useful for a pipeline where pools of starting samples is required.' \
               'Leave blank for 1 sample per well. Max 10 samples per well.',
             options: {
               minimum: 1,
               maximum: 10
             }
  form_field :number_of_wells_to_submit,
             :number_field,
             label: 'Number of wells to submit',
             help:
               'Use this option to create a partial submission. Enter the ' \
               'number of randomly sampled wells to be submitted. ' \
               'Leave blank to use all wells.',
             options: {
               minimum: 1
             }

  form_field :number_of_lanes,
             :number_field,
             label: 'Number of lanes',
             help:
               'The number of sequencing requests for each pool, as the ' \
               'number of lanes of a bulk submission (for Ultima, one ' \
               'request per wafer). Leave blank for one.',
             options: {
               minimum: 1
             }

  validates :submission_template, presence: { message: 'could not be found' }
  validates :number_of_wells_with_samples, numericality: { greater_than: 0, only_integer: true, allow_blank: true }
  validates :number_of_samples_in_each_well, numericality: { greater_than: 0, only_integer: true, allow_blank: true }
  validates :number_of_wells_to_submit, numericality: { greater_than: 0, only_integer: true, allow_blank: true }
  validates :number_of_lanes,
            numericality: { greater_than: 0, only_integer: true,
                            allow_blank: true }
  validates :percent_phix_requested,
            numericality: { greater_than_or_equal_to: 0, less_than_or_equal_to: 100, only_integer: true,
                            allow_blank: true }

  validate :validate_submission_template_exists
  validate :validate_plate_exists
  validate :validate_plate_purpose_exists
  validate :validate_library_type_exists
  validate :validate_primer_panel_exists
  validate :validate_requested_flowcell_type_exists
  validate :validate_ultima_application_exists
  validate :validate_study_exists
  validate :validate_project_exists

  #
  # Returns a default copy of the UatAction which will be used to fill in the form
  #
  # @return [UatActions::TestSubmission] A default object for rendering a form
  def self.default
    new(number_of_samples_in_each_well: 1)
  end

  def self.compatible_submission_templates
    SubmissionTemplate
      .visible
      .each_with_object([]) do |submission_template, compatible|
        next unless submission_template.input_asset_type == 'Well'

        compatible << submission_template.name
      end
  end

  #
  # Generates a plate submission for the given template.
  # A partial submission is possible if the number_of_wells_to_submit form field has been set.
  #
  # @return [Boolean] Returns true if the action was successful, false otherwise
  # rubocop:disable-next Metrics/AbcSize, Metrics/MethodLength, Metrics/CyclomaticComplexity, PerceivedComplexity
  def perform
    order =
      submission_template.create_order!(
        study: study,
        project: project,
        user: user,
        assets: assets,
        request_options: order_request_options
      ) do |new_order|
        apply_number_of_lanes(new_order)
        new_order.create_submission(user_id: new_order.user_id)
      end
    plates.each_with_index do |plate, index|
      report["plate_barcode_#{index}"] = plate.human_barcode
    end
    report['submission_id'] = order.submission.id
    report['library_type'] = order.request_options[:library_type] if order.request_options[:library_type].present? &&
      order.request_options[:library_type] != 0
    report['primer_panel'] = order.request_options[:primer_panel_name] if order.request_options[
      :primer_panel_name
    ].present?
    report['requested_flowcell_type'] = requested_flowcell_type if requested_flowcell_type.present?
    report['percent_phix_requested'] = percent_phix_requested if percent_phix_requested.present?
    report['ultima_application'] = ultima_application_name if ultima_application_name.present?
    report['study_name'] = order.study.name
    report['project_name'] = order.project.name
    report['number_of_wells_with_samples'] =
      plates.sum { |plate| plate.wells.with_aliquots.size }
    report['number_of_samples_in_each_well'] =
      plates.first.wells.with_aliquots.first.aliquots.size
    report['number_of_wells_to_submit'] = assets.size
    report['number_of_lanes'] = lanes
    order.submission.built!
    true
  end

  private

  # Validates that the submission template exists for the specified submission
  # template name.
  #
  # @return [void]
  def validate_submission_template_exists
    return if submission_template_name.blank? # already validated by presence
    return if SubmissionTemplate.exists?(name: submission_template_name)

    message = format(ERROR_SUBMISSION_TEMPLATE_DOES_NOT_EXIST, submission_template_name)
    errors.add(:submission_template_name, message)
  end

  # Validates that a plate exists for each specified plate barcode. It is
  # skipped if no barcode is provided, because a new plate is generated.
  #
  # @return [void]
  def validate_plate_exists
    plate_barcodes.each do |barcode|
      next if Plate.find_by_barcode(barcode).present?

      errors.add(:plate_barcode, format(ERROR_PLATE_DOES_NOT_EXIST, barcode))
    end
  end

  # Validates that the plate purpose exists for the specified plate purpose
  # name. It will be skipped if a barcode specified. It will be also skipped
  # when no purpose is provided because an appropriate purpose will be used when
  # generating a new plate.
  #
  # @return [void]
  def validate_plate_purpose_exists
    return if plate_barcode.present? # takes precedence over plate purpose
    return if plate_purpose_name.blank? # an appropriate purpose will be used
    return if PlatePurpose.exists?(name: plate_purpose_name)

    message = format(ERROR_PLATE_PURPOSE_DOES_NOT_EXIST, plate_purpose_name)
    errors.add(:plate_purpose_name, message)
  end

  # Validates that the library type exists for the specified library type name.
  # It is skipped if no library type name is provided because the first library
  # type found will be used.
  #
  # return [void]
  def validate_library_type_exists
    return if library_type_name.blank? # first library type found will be used
    return if LibraryType.exists?(name: library_type_name)

    message = format(ERROR_LIBRARY_TYPE_DOES_NOT_EXIST, library_type_name)
    errors.add(:library_type_name, message)
  end

  # Validates that the primer panel exists for the specified primer panel name.
  # It is skipped if no primer panel name is provided because it is not
  # applicable for the current submission template.
  #
  # return [void]
  def validate_primer_panel_exists
    return if primer_panel_name.blank? # not applicable for the template
    return if PrimerPanel.exists?(name: primer_panel_name)

    message = format(ERROR_PRIMER_PANEL_DOES_NOT_EXIST, primer_panel_name)
    errors.add(:primer_panel_name, message)
  end

  # Validates that the requested flowcell type exists for the specified requested flowcell type.
  # It is skipped if no requested flowcell type is provided because it is not
  # applicable for the current submission template.
  #
  # return [void]
  def validate_requested_flowcell_type_exists
    return if requested_flowcell_type.blank? # not applicable for the template
    return if FlowcellType.exists?(name: requested_flowcell_type)

    message = format(ERROR_REQUESTED_FLOWCELL_TYPE_DOES_NOT_EXIST, requested_flowcell_type)
    errors.add(:requested_flowcell_type, message)
  end

  # Validates that the Ultima application exists for the specified Ultima
  # application name. It is skipped if no Ultima application name is provided
  # because it is not applicable for the current submission template.
  #
  # return [void]
  def validate_ultima_application_exists
    return if ultima_application_name.blank? # not applicable for the template
    return if UltimaApplication.exists?(name: ultima_application_name)

    message = format(ERROR_ULTIMA_APPLICATION_DOES_NOT_EXIST, ultima_application_name)
    errors.add(:ultima_application_name, message)
  end

  # Validates that the study exists for the specified study name.
  # It is skipped if no study name is provided and the default will be used.
  #
  # return [void]
  def validate_study_exists
    return if study_name.blank? # default set from StaticRecords will be used
    return if Study.exists?(name: study_name)

    message = format(ERROR_STUDY_DOES_NOT_EXIST, study_name)
    errors.add(:study_name, message)
  end

  # Validates that the project exists for the specified project name.
  # It is skipped if no project name is provided and the default will be used.
  #
  # return [void]
  def validate_project_exists
    return if project_name.blank? # default set from StaticRecords will be used
    return if Project.exists?(name: project_name)

    message = format(ERROR_PROJECT_DOES_NOT_EXIST, project_name)
    errors.add(:project_name, message)
  end

  def submission_template
    @submission_template = SubmissionTemplate.find_by(name: submission_template_name)
  end

  def assets
    @assets ||= select_assets
  end

  # take a selection of the wells of each plate to go into the submission
  def select_assets
    plates.flat_map { |plate| select_wells(plate) }
  end

  # take a selection of the wells of the plate
  def select_wells(plate)
    num_wells_to_submit_from_plate = number_of_wells_to_submit.to_i

    # fetch wells with aliquots, and remove duplicates in cases where multiple aliquots per well
    wells_with_aliquots = plate.wells.with_aliquots.uniq

    # return all wells if a subset is not required or the requested number is greater than the total wells with aliquots
    if num_wells_to_submit_from_plate.zero? || num_wells_to_submit_from_plate > wells_with_aliquots.size
      wells_with_aliquots
    else
      # N.B. sort the array after random sampling to get back into original well order
      wells_with_aliquots.sample(num_wells_to_submit_from_plate).sort_by(&:map_id)
    end
  end

  # The barcodes in the plate barcode field, which takes one or more barcodes
  # separated by spaces.
  def plate_barcodes
    plate_barcode.to_s.split
  end

  # The plates of the plate barcodes, or a new plate if no barcode is given.
  def plates
    @plates ||=
      if plate_barcodes.empty?
        [generate_plate]
      else
        plate_barcodes.map { |barcode| Plate.find_by_barcode(barcode) }
      end
  end

  # Ensures number of samples per occupied well is at least 1
  def num_samples_per_well
    @num_samples_per_well ||=
      if number_of_samples_in_each_well.present? && number_of_samples_in_each_well.to_i.positive?
        number_of_samples_in_each_well.to_i
      else
        1
      end
  end

  # Generates a new plate using a plate generator.
  # The generator is set up with the appropriate parameters, then used to perform the plate generation.
  # After the plate is generated, the barcode is retrieved.
  # @return [Plate] the newly generated Plate object
  def generate_plate
    generator = setup_generator
    generator.perform
    Plate.find_by_barcode(generator.report['plate_0'])
  end

  # Sets up a plate generator with the appropriate parameters.
  # The generator is created with default settings, then its attributes are set based on the current object's state.
  # The plate purpose name is set to the plate_purpose_name entered by the user, or to the default purpose name if
  # plate_purpose_name is not present.
  # The well count is determined by the `determine_well_count` method.
  # The well layout is set to 'Random'.
  # The number of samples in each well is set to num_samples_per_well.
  # @return [UatActions::GeneratePlates] the configured plate generator
  def setup_generator
    generator = UatActions::GeneratePlates.default
    generator.plate_purpose_name = plate_purpose_name.presence || default_purpose_name
    generator.well_count = determine_well_count
    generator.well_layout = 'Random'
    generator.number_of_samples_in_each_well = num_samples_per_well
    generator.study_name = study_name if study_name.present?
    generator
  end

  def determine_well_count
    num_sample_wells = number_of_wells_with_samples.to_i
    num_sample_wells.zero? ? 96 : num_sample_wells
  end

  def order_request_options
    default_request_options.merge(custom_request_options)
  end

  def default_request_options # rubocop:todo Metrics/MethodLength
    submission_template
      .input_field_infos
      .each_with_object({}) do |ifi, options|
        options[ifi.key] = (
          if ifi.default_value.nil?
            ifi.selection&.first.presence || ifi.max.presence || ifi.min
          else
            ifi.default_value
          end
        )
      end
  end

  # Sets the number of lanes as a bulk submission does: a multiplier for the
  # last request type of the template, e.g. the sequencing requests. Without
  # it, each pool gets one request of that type.
  def apply_number_of_lanes(order)
    return if number_of_lanes.blank?

    order.request_options[:multiplier] ||= {}
    order.request_type_multiplier do |request_type_id|
      order.request_options[:multiplier][request_type_id] = lanes
    end
  end

  # The number of lanes; one if left blank
  def lanes
    number_of_lanes.present? ? number_of_lanes.to_i : 1
  end

  # rubocop:disable-next Metrics/AbcSize
  def custom_request_options
    options = {}
    options[:library_type] = library_type_name if library_type_name.present?
    options[:primer_panel_name] = primer_panel_name if primer_panel_name.present?
    options[:requested_flowcell_type] = requested_flowcell_type if requested_flowcell_type.present?
    options[:percent_phix_requested] = percent_phix_requested if percent_phix_requested.present?
    options[:ultima_application_name] = ultima_application_name if ultima_application_name.present?
    options
  end

  def default_purpose_name
    submission_template.input_plate_purposes.first&.name || PlatePurpose.stock_plate_purpose.name
  end

  # Any helper methods

  def project
    return UatActions::StaticRecords.project if project_name.blank?

    Project.find_by(name: project_name) || UatActions::StaticRecords.project
  end

  #
  # Returns the uat user
  #
  # @return [User] The UAT user can be used in any places where a user is expected.
  def user
    UatActions::StaticRecords.user
  end
end
