require 'spec_helper'

class ConvergeDependencyDownload
  def self.download(chef_run, component: nil)
    chef_run.converge_dsl('aws-parallelcluster-shared') do
      dependency_download 'dcgm' do
        component component
        destination '/tmp/dcgm.rpm'
      end
    end
  end
end

describe 'dependency_download' do
  dcgm = {
    'version' => '4.6.0-1',
    'files' => [
      { 'os' => %w(rhel9 rocky9), 'arch' => 'x86_64', 'component' => 'core',
        'url' => 'https://upstream/core.rpm', 'path' => 'dependencies/nvidia_dcgm/rhel9/core.rpm', 'sha256' => 'aa' },
      { 'os' => %w(amzn2023), 'arch' => 'x86_64', 'component' => 'core', 'url' => 'https://upstream/al.rpm', 'sha256' => 'bb' },
    ],
  }

  context 'from an https mirror' do
    cached(:chef_run) do
      runner(platform: 'rocky', version: '9', step_into: ['dependency_download']) do |node|
        node.automatic['kernel']['machine'] = 'x86_64'
        node.override['cluster']['artifacts_s3_url'] = 'https://us-east-1-aws-parallelcluster.s3.amazonaws.com/archives'
        node.override['cluster']['dependencies']['dcgm'] = dcgm
      end
    end
    cached(:node) { chef_run.node }

    before { ConvergeDependencyDownload.download(chef_run, component: 'core') }

    it 'downloads the mirrored file and checks its sha256' do
      is_expected.to create_remote_file('/tmp/dcgm.rpm').with(
        source: 'https://us-east-1-aws-parallelcluster.s3.amazonaws.com/archives/dependencies/nvidia_dcgm/rhel9/core.rpm',
        checksum: 'aa'
      )
    end
  end

  context 'a file without path' do
    cached(:chef_run) do
      runner(platform: 'amazon', version: '2023', step_into: ['dependency_download']) do |node|
        node.automatic['kernel']['machine'] = 'x86_64'
        node.override['cluster']['dependencies']['dcgm'] = dcgm
      end
    end

    before { ConvergeDependencyDownload.download(chef_run, component: 'core') }

    it 'downloads from upstream' do
      is_expected.to create_remote_file('/tmp/dcgm.rpm').with(source: 'https://upstream/al.rpm', checksum: 'bb')
    end
  end

  context 'from the private test bucket' do
    cached(:chef_run) do
      runner(platform: 'redhat', version: '9', step_into: ['dependency_download']) do |node|
        node.automatic['kernel']['machine'] = 'x86_64'
        node.override['cluster']['artifacts_s3_url'] = 's3://test-bucket/archives'
        node.override['cluster']['dependencies']['dcgm'] = dcgm
      end
    end

    before { ConvergeDependencyDownload.download(chef_run, component: 'core') }

    it 'signs the S3 GET itself' do
      is_expected.to run_ruby_block('download s3://test-bucket/archives/dependencies/nvidia_dcgm/rhel9/core.rpm')
      is_expected.not_to create_remote_file('/tmp/dcgm.rpm')
    end
  end
end
