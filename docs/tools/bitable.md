---
layout: default
title: bitable
parent: Tools
nav_order: 50
---

# bitable

Read and write Feishu/Lark Bitable (多维表格) records **and fields**.

## Prerequisites

- **App scope**: the Lark app needs the `bitable:app` permission
- **Collaborator**: with the default `identity = "tenant"`, the bot must be
  added as a collaborator of the Bitable (or of the containing knowledge
  space). Without this the API answers `91403` / `1254302`.
- **User authorization**: when the bot cannot be added as a collaborator, use
  `identity = "user"` and authorize the app as yourself once with
  `:Chat lark auth`. See [Identity](#identity).
- **Credentials**: `integrations.lark.app_id` and `app_secret` in your config.
  The tool shares the tenant token cache with the Lark IM integration.

The tool reports back either the response `data` (JSON) or a readable error
including the Feishu `log_id`.

```lua
require('chat').setup({
  integrations = {
    lark = {
      app_id = 'cli_xxxxxxxxxxxx',
      app_secret = 'xxxxxxxxxxxxxxxx',
    },
  },
})
```

## Usage

```
@bitable action="<action>" app_token="<bascn...>" [table_id="<tbl...>"] [record_id="<rec...>"] [field_id="<fld...>"]
```

## Actions

| Action         | Method | Required                                  | Description                    |
| -------------- | ------ | ----------------------------------------- | ------------------------------ |
| `list_tables`  | GET    | `app_token`                               | List the tables of a Bitable   |
| `list_fields`  | GET    | `app_token`, `table_id`                   | List the fields of a table     |
| `create_field` | POST   | `app_token`, `table_id`, `field`          | Add a field (column)           |
| `update_field` | PUT    | `app_token`, `table_id`, `field_id`, `field` | Rename or retype a field    |
| `delete_field` | DELETE | `app_token`, `table_id`, `field_id`       | Remove a field and its data    |
| `search`       | POST   | `app_token`, `table_id`                   | Query records (see `body`)     |
| `get`          | GET    | `app_token`, `table_id`, `record_id`      | Read a single record           |
| `create`       | POST   | `app_token`, `table_id`, `fields`         | Add one record                 |
| `update`       | PUT    | `app_token`, `table_id`, `record_id`, `fields` | Modify one record         |
| `delete`       | DELETE | `app_token`, `table_id`, `record_id`      | Remove one record              |
| `batch_create` | POST   | `app_token`, `table_id`, `records`        | Add many records               |
| `batch_update` | POST   | `app_token`, `table_id`, `records`        | Modify many records            |

`action` defaults to `list_tables`.

## Parameters

| Parameter    | Type    | Description                                                        |
| ------------ | ------- | ------------------------------------------------------------------ |
| `action`     | string  | One of the actions above (default: `list_tables`)                  |
| `identity`   | string  | Who the request speaks as: `tenant` (default) or `user`. See [Identity](#identity) |
| `app_token`  | string  | Bitable app token, the `bascn...` segment of the base URL (required) |
| `table_id`   | string  | Table id (`tbl...`), required for every action except `list_tables` |
| `record_id`  | string  | Record id (`rec...`), required for `get` / `update` / `delete`     |
| `field_id`   | string  | Field id (`fld...`), required for `update_field` / `delete_field`  |
| `field`      | object  | Field definition `{ field_name, type, property }` (`create_field` / `update_field`) |
| `fields`     | object  | Record fields keyed by field name or field id (`create` / `update`) |
| `records`    | array   | Array of `{ fields = {...} }` objects (`batch_*`)                  |
| `body`       | object  | Raw search body: `filter` / `sort` / `field_names`                 |
| `page_size`  | integer | Page size, maximum 500                                             |
| `page_token` | string  | Pagination cursor from a previous page                             |

## Identity

Every action can run as one of two identities:

| `identity`        | Token                 | Reaches                                          |
| ----------------- | --------------------- | ------------------------------------------------ |
| `tenant` (default) | `tenant_access_token` | Only bases the **bot** was added to as a collaborator |
| `user`            | `user_access_token`   | Bases the **authorizing person** can open          |

`tenant` is the default, so a setup that already works keeps working unchanged.
When a base belongs to you or a colleague and the bot cannot be invited (common
for personal bases, or when the workspace forbids adding apps), the API answers
`91403` / `1254302` even though the scope is correct — retry with
`identity="user"`:

```
@bitable action="search" app_token="bascnABC123" table_id="tbl1" identity="user"
```

`user` requires a **one time** authorization, because there is no way to obtain
a user token from a tool call: the consent page needs a human.

```vim
:Chat lark auth      " opens the consent page, asks for the code
:Chat lark status    " shows whether a token is stored and how long it lasts
:Chat lark logout    " forget the stored authorization
```

The authorization is stored in `{storage_dir}/integration/lark_user.json` and
the access token is renewed automatically with the refresh token (2 hours on
Feishu), so the consent step is not repeated per call or per restart. To paste
a code you already copied, pass it directly:

```vim
:Chat lark auth https://localhost/callback?code=abc123
```

The `redirect_uri` must be registered in the app's *安全设置 → 重定向 URL*;
override it and the scope with:

```lua
require('chat').setup({
  integrations = {
    lark = {
      app_id = 'cli_xxxxxxxxxxxx',
      app_secret = 'xxxxxxxxxxxxxxxx',
      user = {
        redirect_uri = 'https://localhost/callback',
        scope = 'bitable:app offline_access',
      },
    },
  },
})
```

`offline_access` is what makes Feishu issue a refresh token — without it the
consent step would have to be repeated every two hours.

## Finding the IDs

- **`app_token`**: the `bascn...` segment of the base URL
  (`https://xxx.feishu.cn/base/bascnXXXX`). It is **not** `table_id` and **not**
  a wiki `node_token`. If the Bitable lives inside a wiki, the URL looks like
  `/wiki/wikcnXXXX` and that `wikcn...` value does **not** work here — open the
  Bitable and use *More → Copy link* to get the `bascn...` link instead.
- **`table_id`**: the `tbl...` segment, from `list_tables` or the table URL.
- **`record_id`**: the `rec...` id, from `search` or `get`.
- **`field_id`**: the `fld...` id, from `list_fields`. Field *names* work for
  record values, but `update_field` / `delete_field` need the id.

## Discovery

This tool **cannot enumerate Bitables**. The Bitable API has no list-apps
endpoint, and the drive / wiki traversal actions (`list_files`, `list_spaces`)
are not implemented yet. `app_token` always has to come from you (or from the
base URL) — the tool never guesses one.

## Field definitions

`create_field` / `update_field` take the definition at the top level — it is
**not** wrapped in a `fields` key:

```json
{"field_name":"状态","type":3,"property":{"options":[{"name":"Todo"}]}}
```

| `type` | Field type          | `property` notes                        |
| ------ | ------------------- | --------------------------------------- |
| 1      | Text                | —                                       |
| 2      | Number              | `formatter`                             |
| 3      | Single select       | `options = [{ name = "..." }]`          |
| 4      | Multi select        | `options = [{ name = "..." }]`          |
| 5      | Date / datetime     | `date_formatter`, `auto_fill`           |
| 7      | Checkbox            | —                                       |
| 11     | Person              | `multiple`                              |
| 15     | URL                 | —                                       |
| 17     | Attachment          | —                                       |
| 18     | Link to table       | `table_id` of the target table          |
| 1001   | Created time        | read-only                               |

Notes:

- `create_field` requires both `field_name` and `type`.
- Feishu requires **both** `field_name` and `type` on update as well. To rename
  only, call `list_fields` first and echo the existing `type` back.
- Changing the type of a populated field can fail outright or discard values —
  the API refuses some conversions.
- `delete_field` removes the column **and all data in it**, and cannot be undone.

## Field values

Values are strictly typed — a wrong type silently drops the record:

| Field type       | Value shape                                  |
| ---------------- | -------------------------------------------- |
| Text             | `"abc"` or `[{"type":"text","text":"abc"}]`  |
| Number           | `3`                                          |
| Date / datetime  | milliseconds timestamp (**not** seconds)     |
| Person           | `[{"id":"ou_xxx"}]`                          |
| Multi-select     | `["a","b"]`                                  |
| Single select    | `"a"`                                        |
| Link to table    | `[{"record_ids":["rec_xxx"]}]`                |

Prefer field **ids** over names when fields were renamed; `list_fields`
returns both.

## Examples

```
# discover tables
@bitable action="list_tables" app_token="bascnABC123"

# inspect field definitions before writing
@bitable action="list_fields" app_token="bascnABC123" table_id="tbl1"

# add a single-select field
@bitable action="create_field" app_token="bascnABC123" table_id="tbl1" field={"field_name":"状态","type":3,"property":{"options":[{"name":"Todo"},{"name":"Done"}]}}

# rename a field (echo the existing type back — Feishu requires both)
@bitable action="update_field" app_token="bascnABC123" table_id="tbl1" field_id="fld1" field={"field_name":"Status","type":3}

# remove a field and all its data
@bitable action="delete_field" app_token="bascnABC123" table_id="tbl1" field_id="fld1"

# list records (no filter)
@bitable action="search" app_token="bascnABC123" table_id="tbl1"

# filtered + sorted query
@bitable action="search" app_token="bascnABC123" table_id="tbl1" body={"filter":{"conjunction":"and","conditions":[{"field_name":"Status","operator":"is","value":["Done"]}]},"sort":[{"field_name":"Created","desc":true}],"field_names":["Name","Status"]}

# create one record
@bitable action="create" app_token="bascnABC123" table_id="tbl1" fields={"Name":"hello","Count":3}

# update one record
@bitable action="update" app_token="bascnABC123" table_id="tbl1" record_id="rec1" fields={"Count":4}

# batch create
@bitable action="batch_create" app_token="bascnABC123" table_id="tbl1" records=[{"fields":{"Name":"a"}},{"fields":{"Name":"b"}}]
```

## Pagination

`page_size` is capped at 500. For larger tables, loop with `page_token`:

```
@bitable action="search" app_token="bascnABC123" table_id="tbl1" page_size=500
@bitable action="search" app_token="bascnABC123" table_id="tbl1" page_size=500 page_token="<next>"
```

## Notes

{: .info }
> - Requires `curl` to be installed and available in PATH
> - Record and field bodies are piped over stdin, so values never appear in the
>   process command line
> - Cancelling while the tenant token is still being fetched aborts the call
>   without firing the request — a cancelled write never touches your table
> - The tenant token is cached and shared with the Lark IM integration; a
>   single refresh covers both
> - The user token is renewed from the stored refresh token, so `identity="user"`
>   survives a restart without asking you to authorize again
> - The app secret and the authorization code travel over stdin, never in argv,
>   where other processes could read them via `ps`
> - Reading and writing need the bot to be a collaborator of the Bitable, unless
>   `identity="user"` is used

## Troubleshooting

| Error              | Cause                                                    |
| ------------------ | -------------------------------------------------------- |
| `91403` / `1254302`| The bot is not a collaborator of the Bitable. Add the bot, or retry with `identity="user"` |
| `1254005`          | The app is missing the `bitable:app` scope               |
| `Invalid JSON`     | Network/proxy returned a non-JSON page (check `log_id`)  |
| `user_access_token is not available` | No stored authorization — run `:Chat lark auth` |
| `invalid_grant`    | The refresh token was revoked or expired — run `:Chat lark auth` again |

