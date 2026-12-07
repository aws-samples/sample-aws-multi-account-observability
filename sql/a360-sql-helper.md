# This file is a utility guide for you to implement other tasks

## 1. Drop all views within the database
Copy paste it in the quyery editor to remove the views

```
-- v2.9.4 additions (both read view_inspector_findings, so drop them first)
DROP VIEW IF EXISTS view_inspector_packages;
DROP VIEW IF EXISTS view_inspector_cves;
-- v2.9.3 additions (drop children before parents in the exposure chain)
DROP VIEW IF EXISTS view_exposure_finding_trait;
DROP VIEW IF EXISTS view_exposure_contributed_finding;
DROP VIEW IF EXISTS view_exposure_findings;
DROP VIEW IF EXISTS view_threat_findings;
DROP VIEW IF EXISTS view_security_standards;
DROP VIEW IF EXISTS view_ai_inventory;
-- v2.9.21 baseline views
DROP VIEW IF EXISTS view_waf_rules_detailed;
DROP VIEW IF EXISTS view_waf_rules;
DROP VIEW IF EXISTS view_trusted_advisor_checks;
DROP VIEW IF EXISTS view_summary;
DROP VIEW IF EXISTS view_service_resources_summary;
DROP VIEW IF EXISTS view_service_resources;
DROP VIEW IF EXISTS view_secrets_manager_secrets;
DROP VIEW IF EXISTS view_resilience_hub_apps;
DROP VIEW IF EXISTS view_products;
DROP VIEW IF EXISTS view_product_summary;
DROP VIEW IF EXISTS view_product_acct;
DROP VIEW IF EXISTS view_marketplace_usage;
DROP VIEW IF EXISTS view_kms_keys;
DROP VIEW IF EXISTS view_inventory_patches;
DROP VIEW IF EXISTS view_inventory_instances;
DROP VIEW IF EXISTS view_inventory_applications;
DROP VIEW IF EXISTS view_inspector_findings;
DROP VIEW IF EXISTS view_health_events;
DROP VIEW IF EXISTS view_guard_duty_findings;
DROP VIEW IF EXISTS view_contact_info;
DROP VIEW IF EXISTS view_config_reports;
DROP VIEW IF EXISTS view_non_compliant_resources;
DROP VIEW IF EXISTS view_config_inventory_summary;
DROP VIEW IF EXISTS view_config_inventory_account_summary;
DROP VIEW IF EXISTS view_config_inventory;
DROP VIEW IF EXISTS view_compute_optimizer_summary;
DROP VIEW IF EXISTS view_compute_optimizer;
DROP VIEW IF EXISTS view_cloudtrail_logs;
DROP VIEW IF EXISTS view_certificates;
DROP VIEW IF EXISTS view_application_signals;
DROP VIEW IF EXISTS view_alternate_contacts;
DROP VIEW IF EXISTS view_acct_summary;
DROP VIEW IF EXISTS view_acct_support_tickets;
DROP VIEW IF EXISTS view_acct_serv_cost;
DROP VIEW IF EXISTS view_acct_serv;
DROP VIEW IF EXISTS view_acct_security_findings_summary;
DROP VIEW IF EXISTS view_acct_security_findings_details;
DROP VIEW IF EXISTS view_acct_security;
DROP VIEW IF EXISTS view_acct_products;
DROP VIEW IF EXISTS view_acct_logs;
DROP VIEW IF EXISTS view_acct_log_messages;
DROP VIEW IF EXISTS view_acct_cost_rep_forecast;
DROP VIEW IF EXISTS view_acct_cost_rep;
DROP VIEW IF EXISTS view_accounts;
DROP VIEW IF EXISTS view_support_tickets;
DROP VIEW IF EXISTS view_ri_sp_daily_savings;
```

## 2. Managing products via Query editor

### 2.1 Creating products
Example Scripts: to Creating Products

```
INSERT INTO products (name, owner, position, description) VALUES
('Cloud Infrastructure Platform', 'John Smith', 'Platform Engineering Manager', 'Core cloud infrastructure and platform services')
```

### 2.2 Associating products to accounts
Example Script: Associate accounts with products (each product gets 2 accounts)

```
INSERT INTO product_accounts (product_id, account_id) 
SELECT p.id, a.id 
FROM products p 
CROSS JOIN accounts a 
WHERE a.account_id IN ('123456789012', '234567890123', '345678901234', '456789012345')
AND (
  (p.name = 'Cloud Infrastructure Platform' AND a.account_id IN ('123456789012', '234567890123')) OR
  (p.name = 'Data Analytics Suite' AND a.account_id IN ('345678901234', '456789012345')) 
);
```

## 3. TRUNCATE all records in the database

```
-- Truncate all tables with CASCADE
TRUNCATE TABLE 
    accounts,
    contact_info,
    alternate_contacts,
    services,
    cost_reports,
    service_costs,
    cost_forecasts,
    security,
    findings,
    products,
    product_accounts,
    logs,
    log_messages,
    config_reports,
    non_compliant_resources,
    service_resources,
    compute_optimizer,
    config_inventory,
    guard_duty_findings,
    kms_keys,
    waf_rules,
    waf_rules_detailed,
    cloudtrail_logs,
    secrets_manager_secrets,
    certificates,
    inspector_findings,
    inventory_instances,
    inventory_applications,
    inventory_patches,
    marketplace_usage,
    trusted_advisor_checks,
    health_events,
    application_signals,
    resilience_hub_apps,
    support_tickets,
    ri_sp_daily_savings,
    -- v2.9.3 additions - Security Hub V2 (OCSF) and AI inventory
    exposure_findings,
    exposure_contributed_finding,
    exposure_finding_trait,
    threat_findings,
    security_standards,
    ai_inventory
RESTART IDENTITY CASCADE;

```

## 4. Swap ai_inventory UNIQUE constraint from resource_guid to resource_id

For clusters where an earlier partial run of the v2.9.3 migration created
`ai_inventory` with `UNIQUE (account_id, resource_guid)`. Aligns the key with
`exposure_contributed_finding.resource_uid` so exposures join directly.

```
ALTER TABLE ai_inventory DROP CONSTRAINT IF EXISTS ai_inventory_account_id_resource_guid_key;
ALTER TABLE ai_inventory ADD CONSTRAINT ai_inventory_account_id_resource_id_key UNIQUE (account_id, resource_id);
```