-- Upgrade v2.9.3 -> v2.9.4: Inspector CVE detail
-- The RDS Data API runs one statement per call: run each statement below on its own.

-- Step 1: add CVE, resource and package columns to inspector_findings
ALTER TABLE inspector_findings
    ADD COLUMN IF NOT EXISTS last_observed_at TIMESTAMP WITH TIME ZONE,
    ADD COLUMN IF NOT EXISTS updated_at TIMESTAMP WITH TIME ZONE,
    ADD COLUMN IF NOT EXISTS fix_available VARCHAR(20),
    ADD COLUMN IF NOT EXISTS exploit_available VARCHAR(20),
    ADD COLUMN IF NOT EXISTS resource_type VARCHAR(100),
    ADD COLUMN IF NOT EXISTS resource_id VARCHAR(512),
    ADD COLUMN IF NOT EXISTS resource_name VARCHAR(512),
    ADD COLUMN IF NOT EXISTS resource_region VARCHAR(50),
    ADD COLUMN IF NOT EXISTS package_name TEXT,
    ADD COLUMN IF NOT EXISTS package_version VARCHAR(255),
    ADD COLUMN IF NOT EXISTS package_manager VARCHAR(50),
    ADD COLUMN IF NOT EXISTS fixed_in_version VARCHAR(255),
    ADD COLUMN IF NOT EXISTS remediation TEXT,
    ADD COLUMN IF NOT EXISTS source_url TEXT,
    ADD COLUMN IF NOT EXISTS cve_id VARCHAR(100),
    ADD COLUMN IF NOT EXISTS cvss_score NUMERIC(4,1),
    ADD COLUMN IF NOT EXISTS cvss_severity VARCHAR(20),
    ADD COLUMN IF NOT EXISTS cvss_version VARCHAR(10),
    ADD COLUMN IF NOT EXISTS cvss_vector VARCHAR(255),
    ADD COLUMN IF NOT EXISTS epss_score NUMERIC(8,6),
    ADD COLUMN IF NOT EXISTS cve_count INTEGER NOT NULL DEFAULT 0,
    ADD COLUMN IF NOT EXISTS synced_at TIMESTAMP WITH TIME ZONE;

-- Steps 2-5: indexes for CVE lookups
CREATE INDEX IF NOT EXISTS idx_inspector_findings_account_id ON inspector_findings(account_id);
CREATE INDEX IF NOT EXISTS idx_inspector_findings_status ON inspector_findings(status);
CREATE INDEX IF NOT EXISTS idx_inspector_findings_cve_id ON inspector_findings(cve_id);
CREATE INDEX IF NOT EXISTS idx_inspector_findings_resource_id ON inspector_findings(resource_id);

-- Step 6: drop view_inspector_findings. Its "if.*" now expands to the new columns in the
-- middle of the column list, which CREATE OR REPLACE VIEW refuses, so it is dropped first
DROP VIEW IF EXISTS view_inspector_findings;

-- Step 7: recreate view_inspector_findings with the new columns, plus package_layer and ecosystem
CREATE VIEW view_inspector_findings AS
SELECT
    if.*,
    a.account_id as account,
    a.region as account_region,
    a.account_name,
    a.account_type,
    a.category as account_category,
    a.account_status as account_status,
    a.partner_name as account_partner,
    a.customer_name as account_customer,
    CONCAT (a.account_id, '-', a.account_name) as account_full,
    p.name as project_product_name,
    -- Layer of the software stack the finding sits in. Windows findings carry no package
    -- detail; on EC2 they are OS patches (KBs), so an empty package manager on EC2 is OS
    CASE
        WHEN if.type = 'CODE_VULNERABILITY' THEN 'Application code'
        WHEN if.type = 'NETWORK_REACHABILITY' THEN 'Network'
        WHEN if.package_manager = 'OS' THEN 'Operating system'
        WHEN COALESCE(if.package_manager, '') = '' AND if.resource_type = 'AWS_EC2_INSTANCE' THEN 'Operating system'
        WHEN COALESCE(if.package_manager, '') = '' THEN 'Unknown'
        ELSE 'Application library'
    END as package_layer,
    CASE
        WHEN if.type <> 'PACKAGE_VULNERABILITY' THEN NULL
        WHEN if.package_manager = 'OS' THEN 'OS'
        WHEN COALESCE(if.package_manager, '') = '' AND if.resource_type = 'AWS_EC2_INSTANCE' THEN 'OS'
        WHEN COALESCE(if.package_manager, '') = '' THEN 'Unknown'
        WHEN if.package_manager IN ('PYTHON', 'PIP', 'PIPENV', 'POETRY', 'PYTHONPKG') THEN 'Python'
        WHEN if.package_manager IN ('NODE', 'NPM', 'YARN', 'NODEPKG') THEN 'Node.js'
        WHEN if.package_manager IN ('JAVA', 'JAR', 'POM', 'GRADLE') THEN 'Java'
        WHEN if.package_manager IN ('RUST', 'CARGO') THEN 'Rust'
        WHEN if.package_manager IN ('GO', 'GOBINARY', 'GOMOD') THEN 'Go'
        WHEN if.package_manager IN ('DOTNET', 'DOTNET_CORE', 'NUGET') THEN '.NET'
        WHEN if.package_manager IN ('RUBY', 'BUNDLER', 'GEMSPEC') THEN 'Ruby'
        WHEN if.package_manager IN ('PHP', 'COMPOSER') THEN 'PHP'
        WHEN if.package_manager = 'GENERIC' THEN 'Runtime / binary'
        ELSE INITCAP(if.package_manager)
    END as ecosystem
FROM
    inspector_findings if
    JOIN accounts a ON if.account_id = a.id
    LEFT JOIN (
        SELECT DISTINCT ON (account_id) account_id, product_id
        FROM product_accounts
        ORDER BY account_id, id
    ) pa ON a.id = pa.account_id
    LEFT JOIN products p ON pa.product_id = p.id;

-- Step 8: create view_inspector_cves - one row per CVE per account and region, ACTIVE findings only
CREATE OR REPLACE VIEW view_inspector_cves AS
SELECT
    c.*,
    a.account_id as account,
    a.region as account_region,
    a.account_name,
    a.account_type,
    a.category as account_category,
    a.account_status as account_status,
    a.partner_name as account_partner,
    a.customer_name as account_customer,
    CONCAT(a.account_id, '-', a.account_name) as account_full,
    p.name as project_product_name,
    -- Every layer the CVE was found in, e.g. 'Application library, Operating system'
    l.package_layers
FROM (
    SELECT
        account_id,
        cve_id,
        -- Worst Inspector severity across the CVE's findings
        (ARRAY['CRITICAL','HIGH','MEDIUM','LOW','INFORMATIONAL','UNTRIAGED'])[
            MIN(CASE severity
                    WHEN 'CRITICAL' THEN 1 WHEN 'HIGH' THEN 2 WHEN 'MEDIUM' THEN 3
                    WHEN 'LOW' THEN 4 WHEN 'INFORMATIONAL' THEN 5 ELSE 6 END)
        ] AS severity,
        MAX(cvss_score) AS cvss_score,
        MAX(epss_score) AS epss_score,
        COUNT(*) AS finding_count,
        COUNT(DISTINCT resource_id) AS affected_resources,
        STRING_AGG(DISTINCT resource_type, ', ') AS resource_types,
        STRING_AGG(DISTINCT resource_name, ', ') AS resource_names,
        STRING_AGG(DISTINCT package_name, ', ') AS packages,
        CASE WHEN BOOL_OR(fix_available IN ('YES', 'PARTIAL')) THEN 'YES' ELSE 'NO' END AS fix_available,
        CASE WHEN BOOL_OR(exploit_available = 'YES') THEN 'YES' ELSE 'NO' END AS exploit_available,
        MIN(first_observed_at) AS first_observed_at,
        MAX(last_observed_at) AS last_observed_at,
        MAX(source_url) AS source_url
    FROM inspector_findings
    WHERE status = 'ACTIVE'
      AND cve_id IS NOT NULL AND cve_id <> ''
    GROUP BY account_id, cve_id
) c
    JOIN accounts a ON c.account_id = a.id
    LEFT JOIN (
        SELECT DISTINCT ON (account_id) account_id, product_id
        FROM product_accounts
        ORDER BY account_id, id
    ) pa ON a.id = pa.account_id
    LEFT JOIN products p ON pa.product_id = p.id
    LEFT JOIN (
        SELECT account_id, cve_id,
               STRING_AGG(DISTINCT package_layer, ', ' ORDER BY package_layer) AS package_layers
        FROM view_inspector_findings
        WHERE status = 'ACTIVE'
          AND cve_id IS NOT NULL AND cve_id <> ''
        GROUP BY account_id, cve_id
    ) l ON l.account_id = c.account_id AND l.cve_id = c.cve_id;

-- Step 9: create view_inspector_packages - one row per vulnerable package version, with the
-- version to upgrade to and how many CVEs that clears
CREATE OR REPLACE VIEW view_inspector_packages AS
SELECT
    f.account_id,
    f.account,
    f.account_region,
    f.account_full,
    f.account_type,
    f.account_category,
    f.project_product_name,
    f.package_layer,
    f.ecosystem,
    f.package_name,
    f.package_version,
    -- Highest fixed-in version across the package's CVEs: upgrading to it clears all of them.
    -- Versions are compared on their leading numeric part, so 26.10.0rc1 counts as 26.10.0,
    -- and 'NotAvailable' and other non-numeric values are ignored
    (ARRAY_AGG(f.fixed_in_version ORDER BY
        string_to_array(substring(f.fixed_in_version from '^[0-9]+(?:\.[0-9]+)*'), '.')::int[] DESC)
        FILTER (WHERE f.fixed_in_version ~ '^[0-9]'))[1] AS upgrade_to,
    (ARRAY['CRITICAL','HIGH','MEDIUM','LOW','INFORMATIONAL','UNTRIAGED'])[
        MIN(CASE f.severity
                WHEN 'CRITICAL' THEN 1 WHEN 'HIGH' THEN 2 WHEN 'MEDIUM' THEN 3
                WHEN 'LOW' THEN 4 WHEN 'INFORMATIONAL' THEN 5 ELSE 6 END)
    ] AS severity,
    COUNT(DISTINCT f.cve_id) AS cve_count,
    COUNT(DISTINCT CASE WHEN f.severity IN ('CRITICAL', 'HIGH') THEN f.cve_id END) AS critical_high_cves,
    -- CVEs that upgrade_to does not clear: Inspector reports no fixed version for them
    COUNT(DISTINCT CASE WHEN COALESCE(f.fixed_in_version, '') !~ '^[0-9]' THEN f.cve_id END) AS cves_without_fix,
    COUNT(*) AS finding_count,
    COUNT(DISTINCT f.resource_id) AS affected_resources,
    STRING_AGG(DISTINCT REPLACE(REPLACE(REPLACE(f.resource_type,
        'AWS_EC2_INSTANCE', 'EC2'), 'AWS_LAMBDA_FUNCTION', 'Lambda'),
        'AWS_ECR_CONTAINER_IMAGE', 'ECR image'), ', ') AS resource_types,
    STRING_AGG(DISTINCT f.resource_name, ', ') AS resource_names,
    MAX(f.cvss_score) AS cvss_score,
    MAX(f.epss_score) AS epss_score,
    CASE WHEN BOOL_OR(f.fix_available IN ('YES', 'PARTIAL')) THEN 'YES' ELSE 'NO' END AS fix_available,
    CASE WHEN BOOL_OR(f.exploit_available = 'YES') THEN 'YES' ELSE 'NO' END AS exploit_available
FROM view_inspector_findings f
WHERE f.status = 'ACTIVE'
  AND f.type = 'PACKAGE_VULNERABILITY'
  AND COALESCE(f.package_name, '') <> ''
GROUP BY f.account_id, f.account, f.account_region, f.account_full, f.account_type,
         f.account_category, f.project_product_name, f.package_layer, f.ecosystem,
         f.package_name, f.package_version;
