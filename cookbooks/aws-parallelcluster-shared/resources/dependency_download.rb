# frozen_string_literal: true

# Copyright:: 2026 Amazon.com, Inc. or its affiliates. All Rights Reserved.
#
# Licensed under the Apache License, Version 2.0 (the "License"). You may not use this file except in compliance
# with the License. A copy of the License is located at http://aws.amazon.com/apache2.0/
# or in the "LICENSE.txt" file accompanying this file. This file is distributed on an "AS IS" BASIS, WITHOUT WARRANTIES
# OR CONDITIONS OF ANY KIND, express or implied. See the License for the specific language governing permissions and
# limitations under the License.

# Download one file of a dependency listed in dependencies.yaml and check its sha256.
#
#   dependency_download 'munge' do
#     destination "#{node['cluster']['sources_dir']}/munge.tar.xz"
#   end
#
# The file is the one the dependency installs on this node's OS and architecture; for a dependency with several
# files per node (e.g. DCGM), pass one of dependency_files(<name>) as `file_record`. It comes from its download_url
# when set, else from <artifacts_s3_url>/<pcluster_s3_path>. artifacts_s3_url can be https:// (public buckets)
# or s3:// (private test bucket, read with the instance role).
resource_name :dependency_download
provides :dependency_download
unified_mode true

property :dependency, String, name_property: true
property :file_record, Hash, description: 'One of dependency_files(<dependency>); default: its only file for this node'
property :destination, String, required: true
property :source_url, [String, nil], description: 'Download from this URL instead (e.g. a regional copy); the sha256 still applies'
property :owner, String
property :group, String
property :mode, String, default: '0644'

default_action :download

action :download do
  record = new_resource.file_record || dependency_file(new_resource.dependency)
  sha256 = record['sha256'].to_s
  file_name = ParallelClusterDependencies.file_name(record)
  if sha256.empty?
    # Files from our buckets are always checked. A file an override downloads from its own download_url may come
    # without a checksum, as overrides did before dependencies.yaml.
    raise "Dependency #{new_resource.dependency}: no sha256 for #{file_name}" unless record['download_url']
    Chef::Log.warn("Dependency #{new_resource.dependency}: #{file_name} has no sha256 and is not checked")
    sha256 = nil
  end
  url = new_resource.source_url || ParallelClusterDependencies.file_url(record, node['cluster']['artifacts_s3_url'])
  destination = new_resource.destination

  if url.start_with?('s3://')
    region = node['cluster']['region']
    ruby_block "download #{url}" do
      block do
        ParallelClusterDependencies::S3Get.download(url, destination, region, node['cluster']['aws_domain'])
        actual = Digest::SHA256.file(destination).hexdigest
        if sha256 && actual != sha256
          ::File.delete(destination)
          raise "Checksum mismatch for #{url}: expected #{sha256}, got #{actual}"
        end
      end
      not_if { ::File.exist?(destination) && (sha256.nil? || Digest::SHA256.file(destination).hexdigest == sha256) }
      retries 3
      retry_delay 5
    end
    file destination do
      owner new_resource.owner if new_resource.owner
      group new_resource.group if new_resource.group
      mode new_resource.mode
    end
  else
    remote_file destination do
      source url
      checksum sha256 if sha256
      owner new_resource.owner if new_resource.owner
      group new_resource.group if new_resource.group
      mode new_resource.mode
      retries 3
      retry_delay 5
    end
  end
end
