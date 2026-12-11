ARG ERPNEXT_VERSION=develop
FROM frappe/erpnext:${ERPNEXT_VERSION}

# Custom changes on top of the official image, kept as unified diffs in patches/.
#
#   patches/frappe/0001-supabase-site-creation.patch
#       Supabase session pooler support for site creation, restore and drop
#       (frappe/database/postgres/setup_db.py).
#   patches/erpnext/0001-plaid-item-per-login.patch
#       Plaid Item doctype: one access token per Plaid login instead of one per Bank,
#       so several logins to the same institution do not overwrite each other.
#   patches/erpnext/0002-postgres-zero-portion-payment-terms-migration.patch
#       Lets one upstream migration patch run on PostgreSQL (UPDATE ... JOIN is
#       MariaDB-only). Without it `bench migrate` from v16 stops at that patch.
#   patches/erpnext/0003-plaid-24-month-history.patch
#       Asks Plaid for 24 months of transaction history when a bank login is linked
#       (Plaid's default is 90 days) and reads that whole window on an account's first sync.
#   patches/erpnext/0004-plaid-link-accounts-across-companies.patch
#       Linking a bank login updates accounts that already exist under another company
#       instead of creating copies under the company picked on the link screen.
#   patches/erpnext/0005-plaid-remove-item-on-delete.patch
#       Deleting a Plaid Item record also removes that login at Plaid.
#   patches/erpnext/0006-plaid-sync-long-histories.patch
#       Sync jobs run on the long queue with a one-hour limit, save every 50 lines, and
#       re-read the whole history window for logins linked in the last three days.
#
# The patches are applied with `git apply`, which is all-or-nothing per patch:
# if the upstream files have changed so that a patch no longer fits, the build
# stops here instead of silently replacing newer upstream code with older copies.
# See patches/README.md for how to refresh a patch when that happens.
#
# The old whole-file SQL compatibility copies (v16 era) are gone on purpose:
# the develop branch (v17) handles PostgreSQL in those files itself.

COPY --chown=frappe:frappe patches/ /tmp/patches/

RUN set -eu; \
    bench_dir=/home/frappe/frappe-bench; \
    echo "Base image app revisions:"; \
    cat "${bench_dir}/app-revisions.json" 2>/dev/null || echo "(app-revisions.json not present in this image)"; \
    for app in frappe erpnext; do \
        cd "${bench_dir}/apps/${app}"; \
        for p in /tmp/patches/${app}/*.patch; do \
            [ -e "$p" ] || continue; \
            if git apply --reverse --check "$p" 2>/dev/null; then \
                echo "ALREADY APPLIED (base image already contains it): ${p}"; \
            else \
                echo "APPLYING: ${p}"; \
                git apply --verbose "$p"; \
            fi; \
        done; \
    done; \
    rm -rf /tmp/patches
