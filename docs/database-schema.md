# Foglio team database

PostgreSQL 17 stores **who can access each team** and the pull request changes GitHub reports. Foglio Dev still saves task boards, notes and attachments in separate libraries on each Mac. A team membership gives access to that workspace. Shared task and note storage is tracked in [#18](https://github.com/Priyadharshan0903/Foglio/issues/18) and [#20](https://github.com/Priyadharshan0903/Foglio/issues/20).

Run `make dev-db` from the repository root, then [open the live schema in Adminer](http://127.0.0.1:8790/?pgsql=postgres&username=foglio&db=foglio&ns=public&schema=). See [local login and example queries](local-development.md#browse-postgresql). The diagram below follows the [Goose migrations](../server/internal/database/migrations) through `00004`. The extra `goose_db_version` table in Adminer tracks migrations.

## Tables and relationships

Each line represents one foreign key. The fork marks the side that can have many rows. PK means primary key and FK means foreign key. Columns marked PK in the same table form a single key together.

```mermaid
erDiagram
    direction LR
    users ||--o{ org_members : joins
    organizations ||--o{ org_members : grants
    organizations ||--o{ teams : contains
    org_members ||--o{ team_members : qualifies
    teams ||--o{ team_members : includes
    teams ||--o{ team_invites : receives
    team_members ||--o{ team_invites : issues
    organizations ||--o{ org_member_events : records
    users |o--o{ org_member_events : actor
    users |o--o{ org_member_events : subject
    github_pull_requests ||--o{ github_reviews : receives

    users {
        uuid id PK
        text issuer
        text subject
        text email "nullable"
        timestamptz created_at
    }
    organizations {
        uuid id PK
        text name
        timestamptz created_at
    }
    org_members {
        uuid org_id PK, FK
        uuid user_id PK, FK
        text role "owner, admin, member"
        timestamptz joined_at
    }
    teams {
        uuid id PK
        uuid org_id FK
        text name
        text ticket_key
        bigint last_number
        timestamptz created_at
    }
    team_members {
        uuid org_id FK
        uuid team_id PK, FK
        uuid user_id PK, FK
        timestamptz joined_at
    }
    team_invites {
        bytea token_hash PK
        uuid org_id FK
        uuid team_id FK
        uuid created_by FK
        timestamptz expires_at
        timestamptz accepted_at "nullable"
    }
    org_member_events {
        bigint id PK
        uuid org_id FK
        uuid actor_id FK "nullable"
        uuid user_id FK "nullable"
        text previous_role "nullable"
        text new_role "nullable"
        timestamptz occurred_at
    }
    github_deliveries {
        uuid id PK
        text event
        timestamptz received_at
    }
    github_pull_requests {
        bigint repository_id PK
        bigint number PK
        text repository
        text title
        text url
        text head_ref
        text state "open, closed"
        boolean draft
        timestamptz merged_at "nullable"
        timestamptz updated_at
    }
    github_reviews {
        bigint id PK
        bigint repository_id FK
        bigint number FK
        bigint reviewer_id
        text state "approved, changes_requested, dismissed"
        timestamptz submitted_at
    }
```

## Follow one invitation

1. A user is identified by the unique pair `(issuer, subject)`. Email is optional. Creating an organization makes that user its owner and joins them to the first team.
2. A team belongs to one organization. The ticket key is unique within that organization. Two organizations can both have a `PLAT` team. The database reserves `last_number` for future server numbering.
3. An owner or admin who belongs to a team can issue a code. The database stores its 32-byte digest. A code expires after seven days and can be accepted once.
4. Accepting the code creates any missing organization membership and grants access to the invited team. An existing organization role stays intact. Other teams require their own grants.
5. Removing the organization membership cascades to that user's team memberships in that organization. Codes they issued for those teams disappear with the grants. The account, other organizations and local files remain.

### Composite foreign keys

| Child columns | Required parent columns | What this enforces |
| --- | --- | --- |
| `team_members(org_id, team_id)` | `teams(org_id, id)` | The team belongs to the stated organization. |
| `team_members(org_id, user_id)` | `org_members(org_id, user_id)` | The team member belongs to the same organization. |
| `team_invites(org_id, team_id)` | `teams(org_id, id)` | The code is scoped to that organization's team. |
| `team_invites(team_id, created_by)` | `team_members(team_id, user_id)` | The issuer belongs to the team. |

### Organization history

The API writes the membership change and its event in one transaction. The event stores the acting user and affected user separately. History starts when migration 00003 is applied. Joining another team in the same organization leaves the existing organization role unchanged and creates no duplicate organization event.

| Previous role | New role | Meaning |
| --- | --- | --- |
| Empty | Owner or member | Created or joined the organization |
| Member | Admin | Promoted |
| Admin | Member | Demoted |
| Any removable role | Empty | Removed from the organization |

Removing a membership keeps its history. Deleting a user account clears that user's references on events. Deleting an organization removes its events. Direct SQL edits bypass API validation and history recording.

### GitHub pull requests

The webhook saves the delivery ID and the change it caused in one transaction. A repeated ID changes nothing. IDs are cleared after 30 days as new deliveries arrive.

- `github_pull_requests` keeps the newest snapshot of each pull request. Deliveries can arrive out of order, so a snapshot with an older `updated_at` is ignored. If two share the same second, closed wins over open.
- `github_reviews` keeps each approval, change request and dismissal. A plain comment leaves the reviewer's earlier decision in place. A dismissed review stays dismissed.
- `repository_id` and `reviewer_id` are GitHub's numeric IDs. They have no foreign key to Foglio users or teams. Connecting repositories to teams and pull requests to tasks is tracked in [#21](https://github.com/Priyadharshan0903/Foglio/issues/21).
