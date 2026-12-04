# Python Version
# Derived from dependencies.yaml; used in virtualenv paths.
default['cluster']['python-version'] = node['cluster']['python']['version']
default['cluster']['python-major-minor-version'] = node['cluster']['python-version'].split('.')[0, 2].join('.')

# Test mode: install the PyPI dependencies of the virtual environments from the internet instead of the pre-built
# bundles. Python itself always comes from dependencies.yaml (override its entry to use another source).
default['cluster']['install_python_from_internet'] = false

# Opt-out: install the aws-parallelcluster-node package from PyPI instead of the
# official S3 bucket.
default['cluster']['install_node_from_internet'] = false

# ParallelCluster versions
default['cluster']['parallelcluster-version'] = '3.17.0'
default['cluster']['parallelcluster-cookbook-version'] = '3.17.0'
default['cluster']['parallelcluster-node-version'] = '3.17.0'

default['cluster']['official_node_package'] = "#{node['cluster']['s3_url']}/parallelcluster/#{node['cluster']['parallelcluster-node-version']}/node/aws-parallelcluster-node-#{node['cluster']['parallelcluster-node-version']}.tgz"
