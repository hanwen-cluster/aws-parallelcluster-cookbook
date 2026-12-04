# frozen_string_literal: true

# Copyright:: 2026 Amazon.com, Inc. or its affiliates. All Rights Reserved.
#
# Licensed under the Apache License, Version 2.0 (the "License"). You may not use this file except in compliance
# with the License. A copy of the License is located at http://aws.amazon.com/apache2.0/
# or in the "LICENSE.txt" file accompanying this file. This file is distributed on an "AS IS" BASIS, WITHOUT WARRANTIES
# OR CONDITIONS OF ANY KIND, express or implied. See the License for the specific language governing permissions and
# limitations under the License.

require 'digest'
require 'json'
require 'net/http'
require 'openssl'
require 'time'
require 'uri'
require 'yaml'

# Third-party dependencies come from files/dependencies.yaml: what to install (versions, files, checksums).
# The cookbook only knows how to install them. Each entry is loaded as default attributes under
# node['cluster'][<name>], so DevSettings ExtraChefAttributes can replace it, e.g.
#   {"cluster": {"efa": {"version": "1.52.0",
#     "files": [{"download_url": "https://my-host/aws-efa-installer-1.52.0.tar.gz", "sha256": "..."}]}}}
# An override gives the version and every file the node installs (a files list replaces the yaml one).
module ParallelClusterDependencies
  YAML_PATH = ::File.expand_path('../files/dependencies.yaml', __dir__)

  def self.load(path = YAML_PATH)
    YAML.safe_load(::File.read(path)).fetch('dependencies')
  end

  # OS id used by the file selectors in dependencies.yaml.
  def self.os_id(platform, platform_version)
    major = platform_version.to_s.split('.').first
    case platform
    when 'amazon' then 'amzn2023'
    when 'redhat' then "rhel#{major}"
    when 'rocky' then "rocky#{major}"
    when 'ubuntu' then "ubuntu#{platform_version.to_s.delete('.')}"
    else raise "Unsupported platform #{platform} #{platform_version}"
    end
  end

  # The files of a dependency this OS and arch install. A selector (os, arch) missing from a record matches every value.
  def self.select_files(name, entry, os_id, arch)
    raise "Dependency #{name} is not in dependencies.yaml" if entry.nil?
    files = (entry['files'] || []).select do |record|
      (record['os'].nil? || record['os'].include?(os_id)) && (record['arch'].nil? || record['arch'] == arch)
    end
    raise "Dependency #{name} #{entry['version']} has no file for os=#{os_id} arch=#{arch}" if files.empty?
    files
  end

  # Where a node downloads a file from: download_url when set, else our mirror <artifacts_s3_url>/<pcluster_s3_path>.
  def self.file_url(record, artifacts_s3_url)
    return record['download_url'] if record['download_url']
    return "#{artifacts_s3_url}/#{record['pcluster_s3_path']}" if record['pcluster_s3_path']
    raise "Dependency file #{record.to_h} has neither download_url nor pcluster_s3_path"
  end

  def self.file_name(record)
    ::File.basename(record['download_url'] || record['pcluster_s3_path'])
  end

  # An override of the version alone would install the yaml's files under another version label.
  def self.check_override(name, default_entry, entry)
    return if default_entry.nil? || entry['version'] == default_entry['version']
    # Dependencies installed from OS or vendor repositories (e.g. efs) have no files: the version is all there is.
    return if default_entry['files'].to_a.empty?
    return unless entry['files'].to_a.map(&:to_h) == default_entry['files'].to_a.map(&:to_h)
    raise "Dependency #{name}: version #{entry['version']} is overridden without its files. " \
          "Override the files too (download_url and sha256 of each file this node installs)."
  end

  # Download s3://bucket/key with the instance's credentials (SigV4), without the AWS CLI:
  # dependencies are fetched before the CLI is installed, and the test bucket is private.
  module S3Get
    # aws_domain: amazonaws.com, amazonaws.com.cn or the domain of an isolated partition.
    def self.download(s3_url, destination, region, aws_domain)
      uri = URI(s3_url)
      bucket = uri.host
      key = uri.path.sub(%r{^/}, '')
      credentials = instance_credentials
      response = signed_get(bucket, key, region, aws_domain, credentials, destination)
      if %w(301 400).include?(response.code) && response['x-amz-bucket-region']
        response = signed_get(bucket, key, response['x-amz-bucket-region'], aws_domain, credentials, destination)
      end
      return if response.code == '200'
      ::File.delete(destination) if ::File.exist?(destination)
      raise "Could not download #{s3_url}: HTTP #{response.code}"
    end

    def self.signed_get(bucket, key, region, aws_domain, credentials, destination)
      host = "#{bucket}.s3.#{region}.#{aws_domain}"
      path = '/' + key.split('/').map { |part| URI.encode_www_form_component(part).gsub('+', '%20') }.join('/')
      now = Time.now.utc
      amz_date = now.strftime('%Y%m%dT%H%M%SZ')
      date = now.strftime('%Y%m%d')
      headers = {
        'host' => host,
        'x-amz-content-sha256' => 'UNSIGNED-PAYLOAD',
        'x-amz-date' => amz_date,
      }
      headers['x-amz-security-token'] = credentials['Token'] if credentials['Token']
      signed = headers.keys.sort.join(';')
      canonical = ['GET', path, '', headers.sort.map { |k, v| "#{k}:#{v}\n" }.join, signed, 'UNSIGNED-PAYLOAD'].join("\n")
      scope = "#{date}/#{region}/s3/aws4_request"
      to_sign = ['AWS4-HMAC-SHA256', amz_date, scope, Digest::SHA256.hexdigest(canonical)].join("\n")
      key_date = hmac("AWS4#{credentials['SecretAccessKey']}", date)
      signing_key = hmac(hmac(hmac(key_date, region), 's3'), 'aws4_request')
      signature = OpenSSL::HMAC.hexdigest('sha256', signing_key, to_sign)
      headers['authorization'] = "AWS4-HMAC-SHA256 Credential=#{credentials['AccessKeyId']}/#{scope}, " \
                                 "SignedHeaders=#{signed}, Signature=#{signature}"
      request = Net::HTTP::Get.new(path)
      headers.each { |k, v| request[k] = v unless k == 'host' }
      Net::HTTP.start(host, 443, use_ssl: true, read_timeout: 600) do |http|
        http.request(request) do |response|
          next unless response.code == '200'
          ::File.open(destination, 'wb') { |f| response.read_body { |chunk| f.write(chunk) } }
        end
      end
    end

    def self.hmac(key, data)
      OpenSSL::HMAC.digest('sha256', key, data)
    end

    def self.instance_credentials
      if ENV['AWS_ACCESS_KEY_ID'] && ENV['AWS_SECRET_ACCESS_KEY']
        return { 'AccessKeyId' => ENV['AWS_ACCESS_KEY_ID'], 'SecretAccessKey' => ENV['AWS_SECRET_ACCESS_KEY'],
                 'Token' => ENV['AWS_SESSION_TOKEN'] }
      end
      imds = Net::HTTP.new('169.254.169.254', 80)
      imds.open_timeout = 5
      token = imds.request(Net::HTTP::Put.new('/latest/api/token', 'X-aws-ec2-metadata-token-ttl-seconds' => '300')).body
      header = { 'X-aws-ec2-metadata-token' => token }
      role = imds.request(Net::HTTP::Get.new('/latest/meta-data/iam/security-credentials/', header)).body.lines.first.to_s.strip
      raise 'No instance profile: cannot download from a private bucket' if role.empty?
      JSON.parse(imds.request(Net::HTTP::Get.new("/latest/meta-data/iam/security-credentials/#{role}", header)).body)
    end
  end
end

#
# Recipe and resource helpers
#
# The dependencies.yaml entry of a dependency (named dependency_entry, not dependency, because
# dependency_download has a `dependency` property that would shadow it inside resource blocks).
def dependency_entry(name)
  entry = node['cluster'][name]
  raise "Dependency #{name} is not in dependencies.yaml" if entry.nil? || entry['version'].nil?
  ParallelClusterDependencies.check_override(name, node.default['cluster'][name], entry)
  entry
end

def dependency_version(name)
  dependency_entry(name)['version']
end

def dependency_os_id
  ParallelClusterDependencies.os_id(node['platform'], node['platform_version'])
end

# Every file of a dependency this node installs.
def dependency_files(name)
  ParallelClusterDependencies.select_files(name, dependency_entry(name), dependency_os_id, node['kernel']['machine'])
end

# The file of a dependency that installs one file per node.
def dependency_file(name)
  files = dependency_files(name)
  raise "Dependency #{name}: expected one file for this node, found #{files.size}" unless files.size == 1
  files.first
end

def dependency_file_url(name)
  ParallelClusterDependencies.file_url(dependency_file(name), node['cluster']['artifacts_s3_url'])
end

# File name of a dependency file, e.g. to name the local copy.
def dependency_file_name(name)
  ParallelClusterDependencies.file_name(dependency_file(name))
end
