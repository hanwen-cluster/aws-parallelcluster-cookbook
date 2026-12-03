require 'spec_helper'
require_relative '../../../libraries/dependencies'

describe ParallelClusterDependencies do
  let(:entry) do
    {
      'version' => '4.6.0-1',
      'files' => [
        { 'os' => %w(rhel8 rocky8), 'arch' => 'x86_64', 'component' => 'core', 'path' => 'p/el8-x86-core.rpm' },
        { 'os' => %w(rhel8 rocky8), 'arch' => 'aarch64', 'component' => 'core', 'path' => 'p/el8-arm-core.rpm' },
        { 'os' => %w(ubuntu2204), 'component' => 'core', 'url' => 'https://upstream/u2204.deb' },
      ],
    }
  end

  it 'maps platforms to OS ids' do
    expect(described_class.os_id('amazon', '2023')).to eq('amzn2023')
    expect(described_class.os_id('redhat', '8.10')).to eq('rhel8')
    expect(described_class.os_id('rocky', '9.6')).to eq('rocky9')
    expect(described_class.os_id('ubuntu', '24.04')).to eq('ubuntu2404')
  end

  it 'selects the file of the OS, arch and component' do
    expect(described_class.select_file('dcgm', entry, 'rocky8', 'aarch64', 'core')['path']).to eq('p/el8-arm-core.rpm')
    expect(described_class.select_file('dcgm', entry, 'ubuntu2204', 'aarch64', 'core')['url']).to eq('https://upstream/u2204.deb')
  end

  it 'fails when no file or several files match' do
    expect { described_class.select_file('dcgm', entry, 'rhel9', 'x86_64', 'core') }.to raise_error(/found 0/)
    expect { described_class.select_file('dcgm', entry, 'rhel8', 'x86_64') }.to raise_error(/found 0/)
    expect { described_class.select_file('missing', nil, 'rhel8', 'x86_64') }.to raise_error(/not in dependencies.yaml/)
  end

  it 'downloads mirrored files from artifacts_s3_url and the others from upstream' do
    expect(described_class.file_url({ 'path' => 'dependencies/x.tgz', 'url' => 'https://up/x.tgz' }, 's3://bucket/archives'))
      .to eq('s3://bucket/archives/dependencies/x.tgz')
    expect(described_class.file_url({ 'url' => 'https://up/x.tgz' }, 's3://bucket/archives')).to eq('https://up/x.tgz')
  end

  it 'loads the cookbook yaml' do
    deps = described_class.load
    expect(deps).to include('slurm')
    deps.each_value { |dep| expect(dep['version']).to be_a(String) }
  end
end
