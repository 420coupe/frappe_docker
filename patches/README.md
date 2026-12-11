# Patches applied on top of the official `frappe/erpnext` image

The root `Dockerfile` builds `FROM frappe/erpnext:${ERPNEXT_VERSION}` and applies every
`*.patch` file in this folder with `git apply`. Paths inside a patch are relative to the app
repository root (`apps/frappe` or `apps/erpnext` in the image).

| Patch                                                              | What it does                                                                                                                                                                                                                                                                                                                                                                                                                                 |
| ------------------------------------------------------------------ | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `frappe/0001-supabase-site-creation.patch`                         | Supabase session pooler support in `frappe/database/postgres/setup_db.py`: connect the root login to the `postgres` database (the pooler login `postgres.<project-ref>` is not a database name), import the schema with the root login, skip `ALTER DATABASE ... OWNER TO`, and "single-site mode" when the site's `db_name` is `postgres`.                                                                                                  |
| `erpnext/0001-plaid-item-per-login.patch`                          | New `Plaid Item` doctype holding one Plaid access token per login, a `plaid_item` link on Bank Account, and the Plaid Settings / Bank form changes that use it.                                                                                                                                                                                                                                                                              |
| `erpnext/0002-postgres-zero-portion-payment-terms-migration.patch` | Makes one upstream migration patch (`erpnext.patches.v16_0.set_outstanding_for_zero_portion_payment_terms`) run on PostgreSQL. Upstream writes it as `UPDATE ... JOIN`, which PostgreSQL rejects, so `bench migrate` from v16 stops there. The patch adds an `UPDATE ... FROM` version for PostgreSQL and leaves the MariaDB path as it was. Delete this file once upstream fixes it (the build will then stop with "patch does not apply"). |
| `erpnext/0003-plaid-24-month-history.patch` | Requests 730 days of transaction history (`transactions.days_requested`, Plaid's maximum; the default is 90) when a bank login is linked. Plaid fixes the history length at link time, so logins linked before this patch keep their 90 days until they are removed and linked again. The link request is posted with `client.post` because plaid-python 7 drops the `transactions` field from `LinkToken.create`. An account's first sync now reads 730 days back instead of 12 months, and linking an existing Bank Account to a new Plaid login clears its last sync date so the next sync reads the new login's whole history. Applies after `0001`. |
| `erpnext/0004-plaid-link-accounts-across-companies.patch` | One bank login can hold accounts of several companies, but the link screen asks for a single company and upstream only looks for existing Bank Accounts inside that company, so the others were created a second time. `get_existing_bank_account` now also finds a company account under any company: by Plaid account id, then by name, then by bank + mask when exactly one account matches. The account is updated where it is; its company is not changed. Applies after `0003`. |
| `erpnext/0005-plaid-remove-item-on-delete.patch` | Deleting a `Plaid Item` record calls Plaid `/item/remove` for its access token, so a login that was linked again does not stay connected (and billed) at Plaid. Skipped when another Plaid Item record of the same bank holds the same token (records created from one legacy Bank token). A failure at Plaid is logged and does not block the delete. Frappe itself refuses the delete while a Bank Account still links to the record. |
| `erpnext/0006-plaid-sync-long-histories.patch` | Three changes to the transaction sync. (1) Each account's sync job is queued on `long` with a 3600 second limit; the default queue stops a job after 300 seconds, and a stopped job rolled back every line it had stored. (2) The sync commits after every 50 stored lines, so a stopped job keeps its progress and the next sync continues (stored lines are skipped by transaction id). (3) For a Bank Account whose Plaid Item was created in the last 3 days, every sync reads the full 730 day window instead of starting at "Last Integration Date", because Plaid delivers older history some time after a link. Applies after `0004`. |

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
- the patch files above, for the changes that are still needed.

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

## Notes on re-linking for more history

- Plaid fixes the history length when a login is linked. Banks cap it too: Capital One gives 90
  days whatever is requested; Bank of America about 18 months for deposit accounts and 12
  statement cycles for cards.
- Plaid prepares older history in the background after a link. A sync run before it is ready
  stores only the recent lines and moves the account's "Last Integration Date" forward, and later
  syncs start from that date. Patch `0006` avoids this for three days after a link by reading the
  whole window each time. After that, to fetch older lines, clear "Last Integration Date" on the
  Bank Account and sync again; lines already stored for the same login are skipped by transaction id.
- A new login has new transaction ids, so lines stored through the old login are not recognised
  and arrive again. Remove the old copies before reconciling.

## How this was checked (2026-12-10)

On a throwaway PostgreSQL 17 server, with the image built from this branch on
`frappe/erpnext:develop` (frappe `f7bd3fc`, erpnext `c0a663c`):

- Fresh site: `bench new-site` with the same options as in `portainer-stack.yml`, setup
  wizard, journal entries, an inter-company journal entry pair, Trial Balance, Balance
  Sheet, Profit and Loss, General Ledger and Consolidated Financial Statement, then
  `bench migrate`, `bench backup` and `bench restore`.
- Upgrade: a site created with the `main` branch image (v16.20.0) with companies, bank
  accounts, a Plaid Item, a legacy Plaid token on a Bank and a draft journal entry, then
  switched to this image and `bench --site all migrate`. The draft entry that cannot be
  submitted on v16 posts afterwards and the Plaid tokens are still readable.
- Plaid code paths with a stand-in for the Plaid API: two logins to one bank, sync per
  account, refresh by Plaid Item, and the legacy fallback.

Not checked: a real Supabase database (pooler login, single-site mode) and the real Plaid
API.
