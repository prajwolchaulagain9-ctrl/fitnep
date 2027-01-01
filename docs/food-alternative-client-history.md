# Food alternative client history

Use `GET /food-alternative-approvals/client-history` to read the combined timeline for a currently assigned client. The dietitian is resolved from the authenticated request. The existing `GET /food-alternative-approvals/history` serves general history and the raw client exclusion scope.

## Query parameters

| Parameter | Value |
| --- | --- |
| `client_id` | Required stable ID from the assigned client directory |
| `include_general_changes` | Optional `true` or `false`. Defaults to `false` |
| `food_id` | Optional catalogue ID. Matches either historical snapshot, including exchange list foods |
| `exchange_list_id` | Optional stable exchange list ID |
| `action` | Optional legacy audit action, such as `food_approval_updated` |
| `event_type` | Optional projected event type from the response table below |
| `from`, `through` | Optional inclusive Nepal calendar dates in `YYYY-MM-DD` format |
| `after` | Optional opaque cursor from the previous page with the same client and filters |

## Response

The response contains `data.entries` and a nullable `data.next_cursor`. Each entry includes `id`, `approval_id`, `actor_id`, `action`, `occurred_at` in UTC, the relationship `kind` and its applicable IDs. A manual exclusion carries the selected client's `client_id`. For a stable list key, use `(kind, id)` because document IDs are unique within their source.

| Field | Values and meaning |
| --- | --- |
| `event_scope` | `client_specific` for a manual exclusion or a personal audience change. `general` for an applicable configuration change included by the optional filter |
| `event_type` | `created`, `revoked`, `reactivated`, `audience_changed`, `client_reselected`, `exclusion_added` or `exclusion_removed` |
| `before`, `after` | Historical projections. `before` is null for the initial record |
| `food_labels` | In each snapshot, labels keyed by the relationship's food IDs and the filtered food ID where present in that snapshot |
| `exchange_list_name` | In each snapshot with an exchange list, the name recorded at that point in history |
| `audience_mode` | In approval snapshots, `all_clients`, `all_except_selected` or `selected_only` |
| `client_configuration` | In approval snapshots, `explicitly_included`, `explicitly_excluded` or `not_explicitly_configured` for the selected client's current assignment lifecycle |
| `reason` | Optional in the Flutter model. The endpoint omits audit free text because it can contain information about other clients |

For example, a fictional client was removed from a selected-only Rice approval while it remained active for others.

```json
{
  "data": {
    "entries": [
      {
        "id": "Ab123456789012345678",
        "approval_id": "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
        "actor_id": "dietitian-demo",
        "kind": "food_approval",
        "original_food_id": "bhat-cooked",
        "alternative_food_id": "brown-rice-long-grain-cooked",
        "action": "food_approval_updated",
        "event_type": "audience_changed",
        "event_scope": "client_specific",
        "occurred_at": "2026-09-20T05:30:00.000Z",
        "before": {
          "food_labels": {
            "bhat-cooked": "White rice",
            "brown-rice-long-grain-cooked": "Brown rice"
          },
          "audience_mode": "selected_only",
          "client_configuration": "explicitly_included"
        },
        "after": {
          "food_labels": {
            "bhat-cooked": "White rice",
            "brown-rice-long-grain-cooked": "Brown rice"
          },
          "audience_mode": "selected_only",
          "client_configuration": "not_explicitly_configured"
        }
      }
    ],
    "next_cursor": null
  }
}
```

## Flutter integration

1. Use `AuthorizationRepository.assignedClients(search:, after:)` for the client picker and retain the selected client's ID. Use the food catalogue for food selection and pass stable food IDs.
2. Use `FoodAlternativeApprovalRepository.history()` for General approvals and `clientHistory(clientId: ...)` for the selected client. The latter returns `FoodAlternativeClientHistoryEntry` with typed event, scope and snapshot fields.
3. Default Include general changes to off. Use `eventType`, `action`, `foodId`, `exchangeListId`, `from` and `through` as needed. Clear the page and cursor on any client or filter change. Discard responses from previous selections.
4. Append entries in server order. Continue with `nextCursor` even when a page has no matches. A null cursor marks the end. On HTTP 400 with `invalid-history-cursor`, refresh the timeline from page one. On HTTP 403, clear the client results and refresh the assigned-client directory. A connection failure can retry the same request.
5. Build display text from the event type, relationship, and before and after configuration. Label `general` rows as general changes. For a manual exclusion, the optional original food and exchange list IDs distinguish plan-wide, food-specific, list-specific and combined scope. Render historical labels from the response. Approval configuration history alone is insufficient to establish client eligibility or medical suitability.

## Privacy and pagination

The backend validates the active assignment and account role revisions on every page. It reads only events from the current lifecycle, filters obsolete positive selections by their stored assignment key, and projects just the selected client's configuration. Reassignment invalidates the earlier cursor and keeps earlier events out of the new timeline. An authorized legacy assignment without enough lifecycle information returns an empty timeline.

The timeline consumes up to 50 events across both audit scopes per request, ordered by exact Firestore timestamp descending, document ID descending, then client scope first for an exact tie. The cursor tracks the last event scanned. New events written ahead of the cursor appear on refresh. The endpoint reads up to 51 documents per scope, three assignment and account documents, one role lifecycle document when applicable, and one cursor anchor for a maximum of 107 document reads before middleware and billing overhead. Narrow filters can require several pages because food, list, action and client membership are evaluated against existing audit snapshots after the bounded date-range queries.
