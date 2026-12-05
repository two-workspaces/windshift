# Deploy and Host Windshift on Railway

[![Deploy on Railway](https://railway.com/button.svg)](https://railway.com/new/template/windshift?referralCode=sLjDXb&utm_medium=integration&utm_source=button&utm_campaign=windshift)

[Windshift](https://github.com/Windshiftapp/windshift) is a self-hosted, open-source work management platform and Jira alternative. Teams plan work on boards and backlogs, run sprints and milestones, handle customer requests in a service desk with SLAs and a customer portal, write a knowledge base, track time, and manage test cases, all in one app. It can import projects from Jira (connected, or from a CSV export) and Plane. This template runs Windshift 1.0.0-rc1 on Railway with Postgres, with the administrator ready on the first boot.

This is a community template, not made or supported by the Windshift authors.

## About Hosting Windshift

Before deploying, set `ADMIN_EMAIL` to your email. Deploy, wait for the green check, open the Railway domain and sign in with `admin` (or that email) and the password in the Windshift service's `ADMIN_PASSWORD` variable (generated for you). Change the password under your profile afterwards.

**Why the administrator is created for you:** a fresh Windshift shows a setup page that makes whoever fills it in the administrator, and until then its API doesn't ask for a login. On a public address that could be a stranger, so on the first boot this template runs Windshift's own setup from inside the container, before the public port opens.

**Who can sign in:** there is no public sign-up. Invite your team under **Admin > Users**; they get a link to set their password (with email set up) or you set it for them. Customers reach a service desk only through a portal you create.

**Your data:** work items, boards, pages and users are in the Postgres service; attachments, plugins and prompt overrides are on the Windshift service's volume at `/data`. Redeploys and upgrades keep both. Attachments can go to an S3 bucket instead (`STORAGE_BACKEND=s3` and the `S3_*` variables).

**Custom domain:** add it under the Windshift service's Settings > Networking, then set `BASE_URL=https://work.example.com` and redeploy. Passkeys are tied to the domain in `BASE_URL`, so set it before people register passkeys.

**Email (optional):** invitations, notifications and the service desk's email channel need an SMTP server, set in Windshift under Admin. Railway allows outbound SMTP on the Pro plan only. Without it, an administrator can still set people's passwords.

## Common Use Cases

- A software team running sprints, backlogs and releases without a per-seat Jira bill
- An IT or support team answering customer requests in a service desk with SLAs and a portal
- Keeping project docs and a customer-facing knowledge base next to the work they describe
- Moving off Jira: import projects, filters and boards, or a CSV export
- Tracking time and test runs against the same work items

## Dependencies for Windshift Hosting

- Postgres (included)
- For email: SMTP on Railway's Pro plan (optional)

### Deployment Dependencies

- [Windshift on GitHub](https://github.com/Windshiftapp/windshift)
- [Windshift website](https://windshift.sh)
- [Template source](https://github.com/two-workspaces/windshift)

### Implementation Details

- **Services:** Windshift and Postgres 18 on Railway's private network, with a volume for attachments.
- **Secrets:** the administrator password, the session key (`SSO_SECRET`), the metrics token and the Postgres password are generated per deploy. Keep `SSO_SECRET` unchanged: it also encrypts saved SSO and integration credentials.
- **Real visitor addresses:** Railway's edge adds its own address to `X-Forwarded-For`, which would make every visitor look like the same client to Windshift's login lockout and rate limits (so one stranger's wrong passwords could lock everyone out). A small Caddy in front passes Windshift the visitor's real address instead.
- **Metrics:** `/metrics` needs `Authorization: Bearer <WINDSHIFT_METRICS_TOKEN>`.
- **Never crash-looping on a variable:** if `ADMIN_EMAIL` isn't an email address, `ADMIN_PASSWORD` is shorter than 12 characters, `SSO_SECRET` is shorter than 32, `BASE_URL` isn't an address, the volume is missing or Postgres can't be reached, the service shows a page saying what to fix instead of restarting over and over, and the deploy logs say the same.
- **Memory:** Windshift sizes its caches from `WINDSHIFT_MEMORY_LIMIT_MB`, which the template sets from the service's memory limit. In testing with 2,000 work items and attachments, the Windshift service used about 90 MB idle and under 300 MB under load, and Postgres about 260 MB, so it fits the smallest plans (tested with 0.5 GB and 1 GB limits).
- **Left out:** the SSH terminal interface and the coding-agent runner (it needs a Docker host). The AI features work with an LLM provider you add in Admin.
- **Image:** upstream's official `ghcr.io/windshiftapp/windshift:v1.0.0-rc1`, pinned. Its binary is copied into Alpine for the entrypoint, with Caddy alongside.

## Why Deploy Windshift on Railway?

Railway is a singular platform to deploy your infrastructure stack. Railway will host your infrastructure so you don't have to deal with configuration, while allowing you to vertically and horizontally scale it.

By deploying Windshift on Railway, you are one step closer to supporting a complete full-stack application with minimal burden. Host your servers, databases, AI agents, and more on Railway.
