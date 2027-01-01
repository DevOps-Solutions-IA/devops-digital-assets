# review-1 retained findings (not a new review)

review-1.json remains `RECONCILE_REVIEW_FAIL`.
Reviewer: separate-readonly-reviewer
Agent: b0de64e6-c9ae-46c9-8af0-81646e691299
This note enumerates the three critical findings reported at that time. It does not replace or erase review-1.json.

1. Incomplete evidence pack (missing pack-level SHA256SUMS and incomplete command/log coverage at first review).
2. Memory still F02-011-PUBLISHED while Git F02 had advanced four commits (`79dea44`, `fe69043`, `9f5b10e`, `408727c`).
3. Published HEAD `408727c` was rustfmt-dirty; reconcile changes were uncommitted.

Those findings were valid at review-1. Later pack completion, rustfmt, and the planned post-commit journal step address pack/hygiene; memory alignment remains a protocol step after the evidence commit.
