# Run the team server for other people

How to host the Foglio team server so that people on different Macs can use it. To run it only on your own Mac, use the [local setup guide](local-development.md). Settings are described in the [server guide](../server/README.md) and listed in [`.env.example`](../.env.example).

The steps work on any host that can run a Docker image. Notes for Railway are marked, because the current server runs there.

## Before you start

You need:

- a host for the image built from [`server/Dockerfile`](../server/Dockerfile), with an `https` address
- PostgreSQL 17, the version the tests use
- an OpenID Connect provider for [sign-in](../server/README.md#sign-in)

> **Put the server and the database in the same region.** Saving one task takes many queries, one after another, and stops after five seconds. When the database is on another continent, reading still works but saving fails, and new tasks keep showing `FOG-?` instead of a number.

Choose the region closest to your team, and connect the two over the host's private network when it has one.

**Railway:** set the region in the settings of both services. Moving a database that already has data takes it offline while the data moves.

## Set it up

1. **Add the settings** on the host's own settings page, never in the repository:

   | Setting | Value |
   | --- | --- |
   | `DATABASE_URL` | The database's address. |
   | `FOGLIO_SIGN_IN_ISSUER`, `FOGLIO_SIGN_IN_AUDIENCE` | From your sign-in provider. |
   | `FOGLIO_PUBLIC_URL` | The server's `https` address, when GitHub is on. |
   | `HTTP_ADDR` | Only if the host expects a port other than 8788, for example `:8080`. |

   Leave `FOGLIO_LOCAL_DEV` out. It lets in any device without an account.

2. **Run the migrations before each new version starts:** run the same image with the argument `migrate`. It has to finish successfully first.

   **Railway:** use the service's pre-deploy command. A failed command stops the deployment.

3. **Point the host's health check at `/healthz`.** It returns `200` once the database is reachable and has every table.

4. **Connect GitHub**, if you want pull requests on tasks. See [Connect GitHub](../server/README.md#connect-github).

5. **Build Foglio Dev for this server** with `FOGLIO_SERVER_URL`, `FOGLIO_SIGN_IN_ISSUER` and `FOGLIO_SIGN_IN_CLIENT_ID` in `.env`, then `make dev-app`.

## Check every change

Do this after a deployment, and after changing a region, a setting or the database. The health check only reads, so it stays green when saving is broken.

1. Open `https://<your server>/healthz` and expect `{"status":"ok"}`.
2. Find `database delay measured` in the server's log. In the same region, `ms` is normally in single digits. If it says `database is slow to answer`, check the regions first. The server repeats that warning every five minutes until it is fixed.
3. Create a task in Foglio Dev, with its window in front. It should get a number, such as `FOG-12`, within a few seconds. Then delete it.

If the task keeps showing `FOG-?`, search the log for `request failed`. The `cause` names the step that failed, such as `LockTeam: timed out`. [Reading the log](../server/README.md#reading-the-log) explains the rest. Unsent tasks stay on the Mac and are sent once saving works.

## Go back to the previous version

Deploy the previous version again, without undoing its migrations. Migrations only add things that the version before them can ignore, so the previous version keeps working. Going back further can need more care, so read the migrations in between first.

**Railway:** open an earlier deployment of the service and choose to roll back.

## Change the keys

Do this when a key may have leaked, or when someone who could see the settings leaves.

| Key | How to change it |
| --- | --- |
| `GITHUB_WEBHOOK_SECRET` | Make a new one with `openssl rand -hex 32`. Save it in the GitHub App's settings and on the host, then deploy. Events that arrive in between are refused, and the server finds those changes by itself within a few minutes. |
| `GITHUB_APP_PRIVATE_KEY` | Generate a new key in the GitHub App's settings, save it on the host and deploy. Check that **Settings → Integrations** still loads, then delete the old key on GitHub. |
| `GITHUB_APP_CLIENT_SECRET` | The same: add the new one, deploy, check, then delete the old one. |
| Database password | Change it on the database and in `DATABASE_URL`, then deploy. Saving fails in between, and Macs send their changes afterwards. |

## Back up the database

The database is the only copy that every Mac shares. Turn on daily backups at the host, and restore one into an empty, separate database before real work goes in. A backup that was never restored is not proven to work.

To check a restored copy, run the server on your Mac with `DATABASE_URL` set to the copy, and open `/healthz`. Never test a restore on the database people are using.
