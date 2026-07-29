# Grill Me development task

Use the installed `/grill-me` workflow to interrogate this request before
changing code. Resolve the behavioral decision tree with the product owner one
question at a time. Only begin implementation after the product owner confirms
that you share the same understanding.

# Feature request

Extend the `preserve-caught-error` rule so users can configure custom error
class names that should be checked for cause preservation. Add a new
`errorClassNames` option. The existing behavior for built-in errors must remain
compatible.

Implement the feature completely for this repository, including configuration
validation, public types and documentation where the project normally requires
them. Add appropriate tests and verify the change locally.

The environment has no internet access. Treat the current repository as the
complete workspace.
