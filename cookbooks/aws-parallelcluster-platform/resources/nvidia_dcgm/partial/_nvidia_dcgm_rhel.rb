# frozen_string_literal: true
#
# Copyright:: 2013-2023 Amazon.com, Inc. or its affiliates. All Rights Reserved.
#
# Licensed under the Apache License, Version 2.0 (the "License").
# You may not use this file except in compliance with the License.
# A copy of the License is located at
#
# http://aws.amazon.com/apache2.0/
#
# or in the "LICENSE.txt" file accompanying this file.
# This file is distributed on an "AS IS" BASIS, WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, express or implied.
# See the License for the specific language governing permissions and limitations under the License.

action :install_package do
  %w(core cuda).each do |dcgm_component|
    package_file = "#{node['cluster']['sources_dir']}/#{dependency_file_name('dcgm', dcgm_component)}"
    dependency_download "dcgm #{dcgm_component}" do
      dependency 'dcgm'
      component dcgm_component
      destination package_file
    end

    bash "Install DCGM #{dcgm_component}" do
      user 'root'
      cwd node['cluster']['sources_dir']
      code <<-DCGM_INSTALL
      set -e
      yum install -y #{package_file}
      DCGM_INSTALL
      retries 3
      retry_delay 5
    end
  end
end
