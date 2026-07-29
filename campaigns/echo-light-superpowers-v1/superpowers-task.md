Implement the following Echo documentation correction.

The comments for MustUnixTime, MustUnixTimeMilli, and MustUnixTimeNano
incorrectly say they bind to time.Duration even though their destination type
is *time.Time. Change those comments to time.Time, remove the stray double
spaces, normalize "local Time" to "local time", and change "nano second
precision" to "nanosecond precision". Do not change runtime behavior or public
signatures.

Follow the injected Superpowers workflow. Use the current isolated workspace.
When operator input is required, end with OPERATOR_QUESTION. When the entire
workflow is complete, end with IMPLEMENTATION_COMPLETE.
