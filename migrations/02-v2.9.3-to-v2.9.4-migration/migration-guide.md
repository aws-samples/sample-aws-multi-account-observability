# Migration Script: Upgrade v2.9.3 → v2.9.4

This release lets you answer "which CVEs are in my accounts, and where?" from the analytics database and from AWS Quick chat.

- Run these scripts on a test environment first.
- No existing data is destroyed. Existing `inspector_findings` rows keep their values; the new columns fill in on the next daily run.
- The RDS Data API accepts **one statement per call**. Run the statements in [APPLY-ORDERED.sql](APPLY-ORDERED.sql) one at a time in the Aurora query editor.
- Every statement is safe to re-run (`IF NOT EXISTS` / `DROP VIEW IF EXISTS`).
- Rollback: [APPLY-ORDERED-ROLLBACK.sql](APPLY-ORDERED-ROLLBACK.sql).

---

## 1. What Changed

| Area | Change |
|---|---|
| **Sender** | `get_inspector()` pages through `inspector2:ListFindings` to the end. It sends every `ACTIVE` finding on every run, whatever its age, plus findings that became `CLOSED` or `SUPPRESSED` inside the collection window. Before, it read only the first page and only findings touched inside the window, so most open CVEs never reached the database. Each finding now carries its affected resource (type, ID, readable name, Region), package (name, installed version, fixed-in version, package manager), fix and exploit availability, remediation and advisory URL. |
| **Receiver** | Stores the CVE and CVSS/EPSS fields the v2.9.3 sender already sent but the receiver dropped, plus the new resource and package fields. Loads Inspector rows in batches of 200 per Data API call. Stamps each loaded row with `synced_at`, then sets any stored `ACTIVE` finding that the run did not send to `CLOSED`, so fixed CVEs leave the list. It closes findings only when the sender paged through every finding and every batch loaded. |
| **Chat agent** | New `cloudformation/A360-CVE-Agent.yaml` deploys two SPICE datasets on the views with a daily refresh, a topic that relates them, a space and a "CVE Assistant" chat agent. See section 5. |
| **Schema** | 22 new columns on `inspector_findings` (including `synced_at`), 4 new indexes. |
| **Views** | `view_inspector_findings` recreated with the new columns. New `view_inspector_cves`: one row per CVE per account and Region, `ACTIVE` findings only, with worst severity, highest CVSS/EPSS, affected resource count and names, packages, and fix availability. |
| **IAM** | None. The sender role already has `inspector2:ListFindings`. |

---

## 2. Migrate the Database

Run each statement in [APPLY-ORDERED.sql](APPLY-ORDERED.sql) in order:

| Step | Statement |
|---|---|
| 1 | `ALTER TABLE inspector_findings ADD COLUMN IF NOT EXISTS ...` |
| 2-5 | `CREATE INDEX IF NOT EXISTS idx_inspector_findings_*` |
| 6 | `DROP VIEW IF EXISTS view_inspector_findings` (its `if.*` now expands to new columns in the middle of the list, which `CREATE OR REPLACE VIEW` refuses) |
| 7 | `CREATE VIEW view_inspector_findings ...` |
| 8 | `CREATE OR REPLACE VIEW view_inspector_cves ...` |

---

## 3. Update Lambda Scripts

1. Replace `sender.py` in every sender account and Region.
2. Replace `receiver.py` in the analytics account.

Deploy the receiver before or together with the senders. An old receiver ignores the new fields, so nothing breaks in between.

A sender with many findings now sends a larger payload (about 2 KB per finding, so about 5 MB for 2,500 findings) and makes one `ListFindings` call per 100 findings. Check that the sender Lambda's timeout and memory are adequate for your largest account.

---

## 4. Import the Updated Dashboard Template

`quicksuite/A360-Sample-Template.qs` has a new **Vulnerabilities** sheet, after Security:

| Visual | Dataset | Shows |
|---|---|---|
| KPIs | `view_inspector_cves`, `view_inspector_findings` | Open CVEs, critical CVEs, high CVEs, CVEs with a fix, affected resources |
| CVEs by Account | `view_inspector_cves` | Open CVEs per account, stacked by severity |
| Findings by Resource Type | `view_inspector_findings` | Open findings on EC2, ECR and Lambda |
| Top 10 Resources by Critical and High CVEs | `view_inspector_findings` | The resources to patch first |
| CVEs to Fix First | `view_inspector_cves` | One row per CVE, sorted by EPSS, with fix and exploit availability, affected resources and packages |
| CVEs by Resource | `view_inspector_findings` | Each CVE on each resource, with installed and fixed-in package versions |

The sheet uses the same Product, Category, Environment and Account dropdowns as the other sheets. It has no date pickers, because it shows the current open CVEs.

To get it:

1. Run section 2 first, so both views exist. The import reads each view's columns from the database.
2. Upload the new `A360-Sample-Template.qs` to the S3 location your `A360-QS-Migration` stack points at, then run the `<stack-name>-qs-migration` Lambda from its **Test** tab, as in "Step 7: Migrate Analysis" of the [Option A](../../docs/option-a-serverless-deployment.md#step-7-migrate-analysis) or [Option B](../../docs/option-b-ec2-deployment.md#step-7-migrate-analysis) deployment guide. It creates the two new datasets, reuses the existing ones by name, and imports the template as a new analysis.
3. Optional: copy the Vulnerabilities sheet into your existing analysis, then delete the newly imported one.

If you built your own dataset on `view_inspector_findings`, refresh it so the new columns appear.

---

## 5. Ask About CVEs in Quick Chat

`cloudformation/A360-CVE-Agent.yaml` sets up a "CVE Assistant" chat agent. Deploy it in the analytics account and Region, after section 2.

| Resource | What it does |
|---|---|
| Two datasets | SPICE copies of `view_inspector_cves` (one row per CVE) and `view_inspector_findings` (open findings, one row per CVE per resource), with column descriptions that help chat read the data. Quick topics need SPICE for an Aurora source. |
| Two refresh schedules | Full refresh daily at `RefreshTimeUtc` (default 03:00 UTC, after the 01:00 sender run and the receiver). |
| Topic | Both datasets, related on `account_id` and `cve_id`, with instructions for terms such as "patch first", "critical" and "production". |
| Space | Holds the topic. |
| Agent | "CVE Assistant", attached to the space, with three starter prompts. |
| Custom resource | A small Lambda that grants the owner and viewer access to the agent. `AWS::QuickSight::Agent` has no permissions property, and an agent created by CloudFormation starts with none. |

Parameters:

- `DataSourceArn`: the Aurora data source from Step 6 of the deployment guide (`aws quicksight list-data-sources`).
- `OwnerPrincipalArn`: the Quick user or group that owns the resources, for example `arn:aws:quicksight:<region>:<account>:group/default/AWSAdminGroup`.
- `ViewerPrincipalArn` (optional): a Quick user or group that may ask questions. Use a group, so people can be added later without a stack update.

```bash
aws cloudformation deploy --stack-name a360-cve-agent \
  --template-file cloudformation/A360-CVE-Agent.yaml --capabilities CAPABILITY_IAM \
  --parameter-overrides DataSourceArn=<arn> OwnerPrincipalArn=<arn> ViewerPrincipalArn=<arn>
```

To build the same thing by hand instead, see [Creating a dataset from a database](https://docs.aws.amazon.com/quick/latest/userguide/create-a-database-data-set.html), [Working with AWS Quick Sight Topics](https://docs.aws.amazon.com/quick/latest/userguide/topics.html), [Using Topics in AWS Quick chat](https://docs.aws.amazon.com/quick/latest/userguide/topics-in-chat.html) and [Spaces in AWS Quick](https://docs.aws.amazon.com/quick/latest/userguide/working-with-spaces.html).

**How the answers stay current:** each day the senders send every open finding, and the receiver closes stored findings that are no longer open. The dashboard reads Aurora directly, so it is current once the receiver finishes. The agent reads the SPICE copies, so its answers can be up to a day behind until the next refresh.

Example questions:

- How many critical and high CVEs do we have in each account?
- Which CVEs with a known fix affect the most resources?
- List the CVEs on the instance named `web-server-01`, with the fixed version for each package.
- Which container images have critical CVEs, and which packages cause them?
- Which CVEs have an EPSS score above 0.1?

Access follows the agent, space, topic and dataset permissions. Grant the viewer group only to people who may see vulnerability data for those accounts.

---

## 6. Post-Migration Validation

After the next daily run:

```sql
-- CVE fields are populated (expect most ACTIVE package findings to have a cve_id)
SELECT status, type, COUNT(*) AS findings, COUNT(cve_id) FILTER (WHERE cve_id <> '') AS with_cve
FROM inspector_findings GROUP BY status, type ORDER BY status, type;

-- Top CVEs to fix first
SELECT account_full, cve_id, severity, cvss_score, epss_score, affected_resources, resource_names
FROM view_inspector_cves
WHERE severity IN ('CRITICAL', 'HIGH') AND fix_available = 'YES'
ORDER BY epss_score DESC NULLS LAST LIMIT 20;
```

To cross-check a sender account, compare the `ACTIVE` count with Inspector:

```bash
aws inspector2 list-findings --region <region> \
  --filter-criteria '{"findingStatus":[{"comparison":"EQUALS","value":"ACTIVE"}]}' \
  --query 'length(findings)'
```

The CLI pages automatically, so the number is the full count.

---

## Rollback Plan

1. Redeploy the v2.9.3 `receiver.py` and `sender.py`.
2. Run [APPLY-ORDERED-ROLLBACK.sql](APPLY-ORDERED-ROLLBACK.sql) one statement at a time.

The rollback drops the new columns and their data. Re-applying the migration and the v2.9.4 scripts restores them on the next daily run.
