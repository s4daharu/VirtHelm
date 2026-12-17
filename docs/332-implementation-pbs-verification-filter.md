# Filter reported PBS snapshot results

In **Browse Backup Server → Snapshots**, choose **Verification** to show
only passed, failed, not reported or unrecognized results. Choose **All
results** to remove the filter. The filter combines with the existing
[UTC date and time search](211-implementation-pbs-local-filter.md) across
the loaded response, including rows behind **Show more**. It cannot search
outside the current group or beyond the existing response limit. A partial
response remains labeled even when there are no matches.

Reload keeps the selection for the current group. Leaving the group,
disconnecting or backgrounding clears it. Filtering sends no request and
saves nothing. It uses the [existing snapshot reports](215-implementation-pbs-verification-report.md),
not verification task history, current job health or restore evidence.
This extends BKP-012; it does not implement the BKP-013 task monitor.

A synthetic 320 dp, 200% text widget test checks results beyond the first
page, missing and unrecognized reports, combined filtering, partial data,
reload, Back and request counts. Live PBS 4.2, restricted permissions and
physical Android accessibility remain separate checks.
