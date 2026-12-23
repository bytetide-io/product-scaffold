# approval-1.0.0

Generated from [approval-1.0.0.scxml](approval-1.0.0.scxml).

```mermaid
stateDiagram-v2
    state "pending" as s_pending
    state "approved" as s_approved
    [*] --> s_pending
    s_pending --> s_approved : approve
    s_approved --> [*]
```
