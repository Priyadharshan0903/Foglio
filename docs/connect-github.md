# Connect GitHub on your Mac

Show pull requests on your team's tasks in Foglio Dev, with the server running on your own Mac.

## Before you start

- Finish [Set up a Mac](local-development.md#set-up-a-mac) and start Docker Desktop.
- Have a GitHub account and a repository you are an admin of. A test repository is safest.
- In Foglio Dev, create an organization and a team. You must be the organization's owner.

Run every command from the repository root.

## 1. Set up the server once

Foglio reads GitHub through a GitHub App. Everyone who runs their own server makes their own.

```sh
make github-app
```

1. A page opens in your browser. Choose **Create GitHub App**.
2. GitHub shows a name you can change. Names are unique across GitHub, so pick another one if it is taken. Confirm it.
3. The keys are saved in `.env`. Git ignores this file. Never commit or share it.

Then restart the server so it reads the keys, and open the app:

```sh
make dev-backend
make dev-app
```

## 2. Connect your GitHub account

1. In Foglio Dev, switch to your team in the sidebar.
2. Open **Settings → Integrations** and choose **Connect GitHub**. Your browser opens.
3. Sign in to GitHub and approve the app.
4. If this is your first time, choose which repositories to share and select **Install**. If the app is already installed, choose your account from the list.
5. The last page names your Foglio organization. Choose **Connect**. Nothing is saved before this.
6. When it says **GitHub is connected**, go back to Foglio. The page updates in a few seconds.

Foglio can read pull requests and repository names. It cannot change anything on GitHub.

## 3. Choose the team's repositories

Under **Repositories for** your team, turn on the ones it should see. Everyone in the team can then see their pull request titles and reviews, including from private repositories.

Turning one on loads its 100 most recently updated pull requests.

## 4. Link a pull request

Put the task's ID, such as `TEST-1`, in any one of these. Capitals do not matter.

- The branch name, such as `test-1-search`
- The pull request's title
- The pull request's description

The pull request appears on the task's card and under **Development** in the task. You can also paste its link there.

## 5. Get updates

While the server is running, Foglio asks GitHub for changes every two to three minutes. You do not need to do anything.

### Optional: instant updates

GitHub cannot reach a server on your Mac. To see a change within seconds, let the GitHub CLI forward it.

Install the [GitHub CLI](https://cli.github.com), then run this once:

```sh
gh auth login
gh extension install cli/gh-webhook
grep -q '^GITHUB_WEBHOOK_SECRET=' .env || echo "GITHUB_WEBHOOK_SECRET=$(openssl rand -hex 32)" >> .env
make dev-backend
```

Start forwarding with your own repository in place of `OWNER/REPO`, and leave it running:

```sh
gh webhook forward --repo=OWNER/REPO \
  --events=pull_request,pull_request_review \
  --url=http://127.0.0.1:8788/v1/webhooks/github \
  --secret="$(sed -n 's/^GITHUB_WEBHOOK_SECRET=//p' .env)"
```

This adds a temporary webhook to the repository. Pressing **Control-C** or closing the terminal tab stops it. Foglio finds changes made after that at its next check.

## Change or remove access

- **Manage on GitHub** changes which repositories Foglio may read.
- **Disconnect** removes that account's pull requests from every team. Your tasks stay. The app remains installed on GitHub until you uninstall it there.
- **To start again with a new GitHub App,** delete the old one in your [GitHub developer settings](https://github.com/settings/apps), remove the lines that start with `GITHUB_APP_` from `.env`, and repeat step 1.

## If something fails

| What you see | What to do |
| --- | --- |
| `No rule to make target 'github-app'` | Your branch does not have the server part yet. Switch to one that does. |
| **GitHub isn't set up on this server** | Run `make github-app`, then `make dev-backend`. |
| No **Connect GitHub** button | Only an organization owner sees it. Check that a team is selected, not Personal. |
| **Foglio couldn't reach GitHub** | Check your internet connection. Choose **Try again** if the page has it. Otherwise choose **Connect GitHub** in Foglio again. |
| **This link has expired or was already used** | Links last 15 minutes and work once. Choose **Connect GitHub** in Foglio again. |
| Foglio keeps saying **Finish in your browser** | The last page was not confirmed. Choose **Cancel**, then **Connect GitHub** again. |
| **You need to be an admin of every repository** | Share only repositories you administer, or ask an owner of the GitHub account. |
| A repository is missing from the list | Choose **Manage on GitHub** and share it, then return to Foglio. |
| A pull request does not appear | Check that its repository is on and that it contains the task's ID. Then wait three minutes. |
| Forwarding is on, but the server answers `401` | The secrets do not match. Keep one `GITHUB_WEBHOOK_SECRET` line in `.env`, run `make dev-backend` and start forwarding again. |
| Forwarding is on, but the server answers `404` | The server started without the secret. Check that `.env` has it, then run `make dev-backend`. |
| New changes take a few minutes | This is normal without forwarding. If you use forwarding, check that it is still running. |

The [server guide](../server/README.md#connect-github) covers the settings, the API and a hosted server.
