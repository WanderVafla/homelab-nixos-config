# True if a folder or file name of a skill is safe to use in the activation script, which hermes-agent
# writes without quoting. modules/base/deploy/agent-files.sh accepts the same names.
name: builtins.match "[A-Za-z0-9_][A-Za-z0-9._-]*" name != null
