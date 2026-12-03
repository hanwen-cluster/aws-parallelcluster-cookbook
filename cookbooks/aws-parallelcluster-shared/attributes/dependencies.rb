# Third-party dependencies (versions, files, checksums) from files/dependencies.yaml.
# Override an entry with DevSettings ExtraChefAttributes: {"cluster": {"dependencies": {"<name>": {...}}}}
default['cluster']['dependencies'] = ParallelClusterDependencies.load
