# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Schemas::Provider do
  subject(:provider) { described_class.new(source) }

  let(:source) { instance_double(Schemas::Source, fetch: schema) }
  let(:schema) do
    Schemas::Schema.new(text: '{"type": "object"}', type: :json_schema,
                        version: 2)
  end
  let(:validator) do
    provider.validator_for(subject: 'work-order-schema', version: :latest)
  end

  it 'fetches the schema from the source' do
    validator
    expect(source).to have_received(:fetch).with('work-order-schema', :latest)
  end

  it 'gives a JSON Schema validator for a JSON Schema' do
    expect(validator).to be_a(Schemas::JsonSchemaValidator)
  end

  it 'gives the validator the fetched schema' do
    expect(validator.schema).to eq(schema)
  end

  it 'logs the subject and the version used' do
    allow(Rails.logger).to receive(:info)
    validator
    expect(Rails.logger).to have_received(:info)
      .with('Using schema work-order-schema version 2')
  end

  context 'with a WIP schema' do
    let(:schema) do
      Schemas::Schema.new(text: '{"type": "object"}', type: :json_schema,
                          version: 2, wip: true)
    end

    it 'logs that it is a WIP' do
      allow(Rails.logger).to receive(:info)
      validator
      expect(Rails.logger).to have_received(:info)
        .with('Using schema work-order-schema version 2 (WIP)')
    end
  end

  context 'with a schema type that has no validator' do
    let(:schema) do
      Schemas::Schema.new(text: '{"type": "record"}', type: :avro, version: 1)
    end

    it 'raises unsupported type' do
      expect { validator }.to raise_error(
        Schemas::Provider::UnsupportedType, 'No validator for avro schemas'
      )
    end
  end

  context 'when the source does not hold the schema' do
    before do
      allow(source).to receive(:fetch).and_raise(Schemas::Source::NotFound)
    end

    it 'raises not found' do
      expect { validator }.to raise_error(Schemas::Source::NotFound)
    end
  end

  context 'with a local source' do
    let(:root) { Pathname(Dir.mktmpdir) }
    let(:source) { Schemas::LocalSource.new(root) }

    before do
      root.join('work-order-schema').mkpath
      root.join('work-order-schema/1.json').write('{"required": ["request"]}')
    end

    after { FileUtils.remove_entry(root) }

    it 'gives a validator that checks payloads against the file' do
      expect(validator.validate({}).pluck(:pointer)).to eq([''])
    end
  end

  describe '.configured' do
    it 'uses the local source in the test environment' do
      expect(described_class.configured.source).to be_a(Schemas::LocalSource)
    end

    # As record loaders' WIP files: the test environment turns the setting on
    { true => true, false => false, nil => false }.each do |setting, wip|
      context "with deploy_wip_pipelines #{setting.inspect}" do
        before do
          allow(Rails.application.config).to receive(:deploy_wip_pipelines)
            .and_return(setting)
          allow(Schemas::LocalSource).to receive(:new).and_call_original
          described_class.configured
        end

        it "makes the local source with wip: #{wip}" do
          expect(Schemas::LocalSource).to have_received(:new).with(wip:)
        end
      end
    end

    context 'with the redpanda source setting' do
      before do
        allow(Rails.application.config)
          .to receive(:sapio_schema_source).and_return('redpanda')
      end

      it 'uses the Redpanda source' do
        expect(described_class.configured.source)
          .to be_a(Schemas::RedpandaSource)
      end

      context 'with a registry username and password' do
        before do
          settings = { sapio_schema_registry_username: 'user', sapio_schema_registry_password: 'secret' }
          allow(Rails.application.config).to receive(:try).and_call_original
          settings.each { |name, value| allow(Rails.application.config).to receive(:try).with(name).and_return(value) }
          allow(Schemas::RedpandaSource).to receive(:new).and_call_original
        end

        it 'passes them to the source' do
          described_class.configured
          expect(Schemas::RedpandaSource)
            .to have_received(:new).with('http://test-registry', username: 'user', password: 'secret')
        end
      end

      it 'raises a missing setting error without a registry URL' do
        allow(Rails.application.config)
          .to receive(:sapio_schema_registry_url).and_return(nil)
        expect { described_class.configured }.to raise_error(
          described_class::MissingSetting, /registry_url is not set/
        )
      end
    end

    it 'gives a validator for the schema the test settings name' do
      settings = Rails.application.config
      version = described_class.parse_version(settings.sapio_schema_version)
      validator = described_class.configured.validator_for(
        subject: settings.sapio_schema_subject, version: version
      )
      expect(validator).to be_a(Schemas::JsonSchemaValidator)
    end

    {
      'an unknown source setting' =>
        ['unknown', 'Unknown schema source: "unknown"'],
      'no source setting' => [nil, 'Unknown schema source: nil']
    }.each do |description, (setting, message)|
      context "with #{description}" do
        before do
          allow(Rails.application.config).to receive(:sapio_schema_source)
            .and_return(setting)
        end

        it 'raises an unknown source error' do
          expect { described_class.configured }
            .to raise_error(described_class::UnknownSource, message)
        end
      end
    end
  end

  describe '.parse_version' do
    { 'latest' => :latest, :latest => :latest, '3' => 3, 3 => 3 }
      .each do |value, version|
        it "converts #{value.inspect} to #{version.inspect}" do
          expect(described_class.parse_version(value)).to eq(version)
        end
      end

    it 'raises an invalid version error for anything else' do
      expect { described_class.parse_version('v3') }.to raise_error(
        described_class::InvalidVersion, 'Not a schema version: "v3"'
      )
    end
  end
end
