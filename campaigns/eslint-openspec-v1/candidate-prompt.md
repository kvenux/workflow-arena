# Rule change: custom error classes in `preserve-caught-error`

Extend the `preserve-caught-error` rule so users can configure custom error
class names that should be checked for cause preservation. Add a new
`errorClassNames` option. The existing behavior for built-in errors must remain
compatible.

Implement the feature completely for this repository, including configuration
validation, public types and documentation where the project normally requires
them. Add appropriate tests and verify the change locally.

Use the installed official OpenSpec core workflow. First create change
`preserve-caught-error-custom-classes` with `openspec-propose`; after all
required artifacts pass strict validation, apply it with
`openspec-apply-change`. Ask the operator only when a product decision is
genuinely unresolved.
