# Patches applied on top of the official `frappe/erpnext` image

The root `Dockerfile` builds `FROM frappe/erpnext:${ERPNEXT_VERSION}` and applies every
`*.patch` file in this folder with `git apply`. Paths inside a patch are relative to the app
repository root (`apps/frappe` or `apps/erpnext` in the image).

| Patch                                      | What it does                                                                                                                                                                                                                                                                                                                                |
| ------------------------------------------ | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `frappe/0001-supabase-site-creation.patch` | Supabase session pooler support in `frappe/database/postgres/setup_db.py`: connect the root login to the `postgres` database (the pooler login `postgres.<project-ref>` is not a database name), import the schema with the root login, skip `ALTER DATABASE ... OWNER TO`, and "single-site mode" when the site's `db_name` is `postgres`. |
| `erpnext/0001-plaid-item-per-login.patch`  | New `Plaid Item` doctype holding one Plaid access token per login, a `plaid_item` link on Bank Account, and the Plaid Settings / Bank form changes that use it.                                                                                                                                                                             |

## What the patches were made against

| App     | Branch               | Commit                                     | Date       |
| ------- | -------------------- | ------------------------------------------ | ---------- |
| frappe  | develop (17.0.0-dev) | `19a8e8fa167587fefde6643ff75442e6283f6910` | 2026-12-10 |
| erpnext | develop (17.0.0-dev) | `263123122df35bf5020aa5c70232ce99b9097f94` | 2026-12-09 |

The files the patches touch did not change upstream between 2026-12-06 and those commits, so
the patches also fit the `frappe/erpnext:develop` image built on 2026-12-07.

## Warning: single-site mode wipes the `public` schema

With the Supabase patch, `bench new-site`, `bench reinstall` and `bench drop-site` on a site
whose `db_name` is `postgres` run `DROP SCHEMA public CASCADE` on the Supabase default
database. Everything in that schema is deleted, not only ERPNext tables. Check `db_name` in
the site's `site_config.json` before running any of those commands.

## What was removed and why

The earlier version of this folder held 20 whole files copied from Frappe v16.14 and
ERPNext v16.16/v16.17 and copied over the image. Whole-file copies replace whatever the
image ships, so on a newer base they silently downgrade those files. They were replaced by:

- nothing, for the nine ERPNext SQL compatibility files (`payment_entry.py`,
  `pricing_rule/utils.py`, `financial_statements.py`, `inactive_sales_items.py`,
  `pos_register.py`, `supplier_scorecard_variable.py`, `trends.py`, `inactive_customers.py`,
  `sales_order_analysis.py`) and the two Frappe dashboard files (`number_card.py`,
  `goal.py`). On develop these already use the query builder (`IfNull`, `DateDiff`,
  `order_by=None`, no `FORCE INDEX` on PostgreSQL), so the fixes are upstream.
- the two patch files above, for the changes that are still needed.

The old files are still on the `main` branch for the v16 image.

## When a build stops with "patch does not apply"

Upstream changed one of the patched files. To refresh the patch:

```bash
# 1. Find the commits inside the base image
docker run --rm --entrypoint="" frappe/erpnext:develop cat /home/frappe/frappe-bench/app-revisions.json

# 2. Check out that commit of the app (erpnext shown; same steps for frappe)
git clone https://github.com/frappe/erpnext && cd erpnext
git checkout <erpnext commit from step 1>

# 3. Apply the old patch with a three-way merge and fix any conflict markers by hand
git apply --3way /path/to/frappe_docker/patches/erpnext/0001-plaid-item-per-login.patch

# 4. Write the refreshed patch back and rebuild
git add -A
git diff --cached > /path/to/frappe_docker/patches/erpnext/0001-plaid-item-per-login.patch
```

Then update the commit table above.

## Notes on the Plaid patch

Compared with the v16 version of this customisation, three things follow develop's own
hardening of the Plaid endpoints:

- the server methods are POST only, check permission on Plaid Settings and have type hints;
- access tokens are read with `get_decrypted_password` (on develop the legacy
  `Bank.plaid_access_token` field became an encrypted Password field, so a plain
  `frappe.db.get_value` no longer returns a usable token);
- `get_link_token_for_update` takes `plaid_item` or `bank` and looks the token up on the
  server. The browser never sends an access token.
