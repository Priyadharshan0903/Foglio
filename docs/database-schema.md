# Foglio team database

PostgreSQL 17 stores **who can access each team**, team tasks and notes, and the pull request changes GitHub reports. Foglio Dev syncs tasks and notes through the [sync API](../server/README.md#team-tasks-and-changes) and keeps a copy in the team’s library on each Mac. Attachments stay on the Mac, and so does the personal library.

Run `make dev-db` from the repository root, then [open the live schema in Adminer](http://127.0.0.1:8790/?pgsql=postgres&username=foglio&db=foglio&ns=public&schema=). See [local login and example queries](local-development.md#browse-postgresql). The diagram below follows the [Goose migrations](../server/internal/platform/database/migrations) through `00020`. `task_blocks`, `tasks.labels` and `tasks.project` are still in the database but no longer used, and a later migration removes them. It leaves out the GitHub connection tables from `00008` and `00009`. The extra `goose_db_version` table in Adminer tracks migrations.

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
    teams ||--o{ statuses : orders
    teams ||--o{ tasks : contains
    teams ||--o{ changes : records
    statuses ||--o{ tasks : holds
    tasks |o--o{ tasks : parent
    users |o--o{ tasks : assigned
    users |o--o{ tasks : created
    teams ||--o{ labels : names
    tasks ||--o{ task_subscribers : "followed by"
    team_members ||--o{ task_subscribers : follows
    team_members ||--o{ notifications : receives
    tasks ||--o{ notifications : about
    comments |o--o{ notifications : about
    teams ||--o{ cycles : plans
    cycles |o--o{ tasks : schedules
    tasks ||--o{ comments : "discussed in"
    comments |o--o{ comments : answers
    users |o--o{ comments : writes
    organizations ||--o{ projects : plans
    projects ||--|{ project_teams : "shared with"
    teams ||--o{ project_teams : "works on"
    project_teams |o--o{ tasks : groups
    tasks ||--o{ task_labels : has
    labels ||--o{ task_labels : marks
    tasks ||--o{ task_relations : has
    tasks ||--o{ task_relations : "related to"
    users |o--o{ changes : actor
    changes ||--o{ task_events : details
    teams ||--o{ notes : contains
    users |o--o{ notes : created
    notes |o--o{ notes : "conflict copy"
    teams ||--o{ team_repositories : connects
    team_repositories ||--o{ task_pull_requests : allows
    tasks ||--o{ task_pull_requests : has
    github_pull_requests ||--o{ task_pull_requests : "linked to"

    users {
        uuid id PK
        text issuer
        text subject
        text email "nullable"
        timestamptz created_at
        text name "nullable"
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
        bigint last_seq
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
        text_array ticket_refs
    }
    github_reviews {
        bigint id PK
        bigint repository_id FK
        bigint number FK
        bigint reviewer_id
        text state "approved, changes_requested, dismissed"
        timestamptz submitted_at
    }
    statuses {
        uuid team_id PK, FK
        text id PK
        text name
        text category "backlog, todo, inProgress, done, canceled"
        integer position
        text color "nullable"
    }
    tasks {
        uuid team_id PK, FK
        uuid id PK
        bigint ticket_number
        text title
        text description
        bigint description_version
        text status_id FK
        text rank
        text type "story, task, bug"
        integer priority
        uuid project_id FK "nullable"
        uuid cycle_id FK "nullable"
        uuid assignee_id FK "nullable"
        timestamptz due_at "nullable"
        integer estimate "nullable"
        uuid parent_id FK "nullable"
        bigint version
        timestamptz created_at
        timestamptz updated_at
        timestamptz completed_at "nullable"
        uuid created_by FK "nullable"
        timestamptz started_at "nullable"
        timestamptz canceled_at "nullable"
        date due_on "nullable"
        timestamptz trashed_at "nullable"
    }
    projects {
        uuid id PK
        uuid org_id FK
        text name
        text description
        text status "backlog, planned, started, paused, completed, canceled"
        uuid lead_id FK "nullable"
        date start_on "nullable"
        date target_on "nullable"
        timestamptz created_at
        timestamptz updated_at
    }
    project_teams {
        uuid org_id FK
        uuid project_id PK, FK
        uuid team_id PK, FK
    }
    comments {
        uuid team_id PK, FK
        uuid id PK
        uuid task_id FK
        uuid parent_id FK "nullable"
        uuid author_id FK "nullable"
        text body
        timestamptz created_at
        timestamptz edited_at "nullable"
        timestamptz resolved_at "nullable"
        timestamptz deleted_at "nullable"
    }
    cycles {
        uuid team_id PK, FK
        uuid id PK
        integer number
        text name "nullable"
        date starts_on
        date ends_on
        timestamptz created_at
    }
    task_subscribers {
        uuid team_id PK, FK
        uuid task_id PK, FK
        uuid user_id PK, FK
        boolean subscribed
    }
    notifications {
        bigint id PK
        uuid user_id FK
        uuid team_id FK
        uuid task_id FK
        uuid comment_id FK "nullable"
        text kind "assigned, status, comment, reply"
        uuid actor_id FK "nullable"
        uuid assignee_id FK "nullable"
        text status_name "nullable"
        timestamptz created_at
        timestamptz read_at "nullable"
    }
    labels {
        uuid team_id PK, FK
        uuid id PK
        text name
        text color "nullable"
        timestamptz created_at
    }
    task_labels {
        uuid team_id PK, FK
        uuid task_id PK, FK
        uuid label_id PK, FK
        integer position
    }
    task_relations {
        uuid team_id PK, FK
        uuid task_id PK, FK
        uuid related_id PK, FK
        text kind "blocked_by, relates_to, duplicates"
    }
    notes {
        uuid team_id PK, FK
        uuid id PK
        text title
        text body
        bigint body_version
        text folder
        text pin "nullable"
        uuid conflict_of FK "nullable"
        bigint version
        timestamptz created_at
        timestamptz updated_at
        timestamptz trashed_at "nullable"
        uuid created_by FK "nullable"
    }
    team_repositories {
        uuid team_id PK, FK
        bigint repository_id PK
        uuid connected_by FK "nullable"
        timestamptz connected_at
    }
    task_pull_requests {
        uuid team_id PK, FK
        uuid task_id PK, FK
        bigint repository_id PK, FK
        bigint number PK, FK
        text source "automatic, manual, unlinked"
        uuid changed_by FK "nullable"
        timestamptz changed_at
    }
    changes {
        uuid team_id PK, FK
        bigint seq PK
        text kind
        uuid entity_id "no foreign key"
        uuid op_id "nullable"
        uuid actor_id FK "nullable"
        timestamptz occurred_at
    }
    task_events {
        uuid team_id PK, FK
        bigint seq PK, FK
        text field PK
        jsonb old_value "nullable"
        jsonb new_value "nullable"
    }
```

## Follow one invitation

1. A user is identified by the unique pair `(issuer, subject)`. Name and email are optional and only for display. Creating an organization makes that user its owner and joins them to the first team.
2. A team belongs to one organization. The ticket key is unique within that organization. Two organizations can both have a `PLAT` team. `last_number` is the last ticket number given to a task, and `last_seq` is the team's latest change.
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
| Owner | Admin | Handed the organization to someone else |
| Member or admin | Owner | Became the owner, in the same transaction |
| Any removable role | Empty | Removed from the organization, or left it |

Removing a membership keeps its history. Deleting a user account clears that user's references on events. Deleting an organization removes its events. Direct SQL edits bypass API validation and history recording.

### GitHub pull requests

The webhook saves the delivery ID and the change it caused in one transaction. A repeated ID changes nothing. IDs are cleared after 30 days as new deliveries arrive.

- `github_pull_requests` keeps the newest snapshot of each pull request. Deliveries can arrive out of order, so a snapshot with an older `updated_at` is ignored. If two share the same second, closed wins over open.
- `github_reviews` keeps each approval, change request and dismissal. A plain comment leaves the reviewer's earlier decision in place. A dismissed review stays dismissed.
- `repository_id` and `reviewer_id` are GitHub's numeric IDs. They have no foreign key to Foglio users or teams.
- `ticket_refs` holds the ticket IDs found in the title, description and branch. The description itself is not stored.
- `team_repositories` decides which teams can link and see a repository's pull requests. Removing a row removes its links.
- `task_pull_requests` keeps an `unlinked` row after someone removes a link, so a later event does not add it again.
- The `pull_request_summaries` view works out the state and review result shown on a task.

### Team tasks and changes

- `tasks`, `statuses` and `task_relations` include `team_id` in every key, so a parent, related task or column always belongs to the same team.
- `task_relations` has one row for each pair of tasks. A unique index on the two IDs in order keeps it that way, whichever task holds it.
- `due_on` is the day a task is due. `due_at` is for older apps, and a trigger keeps the day right when the previous server version writes only `due_at`. Both go away in a later release.
- `started_at` is the first time a task was in an "in progress" column. `completed_at` and `canceled_at` are set only while the task is in a column of that kind.
- `labels` belong to one team, and a name is unique in it, ignoring case. `task_labels` keeps the order in which a task shows them.
- `projects` belong to an organization. Both foreign keys of `project_teams` share `org_id`, so a team cannot join another organization's project. A task points at `project_teams`, so it can use only a project of its own team, and loses it when the team leaves the project.
- `comments` point at `(team_id, task_id, parent_id)`, so a reply is always on the same task as the comment it answers. `deleted_at` marks a deleted comment that still has replies.
- `cycles` include both of their dates and never overlap in a team. The API checks that while it holds the team's lock. Whether one is running is worked out from the dates and not stored.
- `task_subscribers` and `notifications` point at `team_members`, so leaving a team removes them. `subscribed` is false for someone who stopped following, so nothing subscribes them again.
- `trashed_at` marks a task in the trash. Its links to other tasks are kept but not shown.
- `changes` has one row for each write and no copy of the content. Readers join it to the current item. A deleted task or note leaves only its `changes` rows, which is how other Macs learn it is gone.
- `task_events` has one row for each field that an edit changed, with the value before and after. The person, the time and the task are in its `changes` row. Deleting the task for good deletes these rows, because they hold what it used to say.
- A write locks its team's row until it commits. Sequence numbers therefore become visible in order.
- A trigger on `teams` adds the four default columns to each new team. Owners and admins can add more. Names are unique in a team, ignoring case.
- `op_id` is unique within a team, so a retried request is saved once.
- `notes` stores the folder as a name, as the Markdown files on the Mac do. There is no folder table, so empty folders are not shared.
- `conflict_of` links a conflict copy to its note. It is cleared if that note is deleted, and the copy stays.
