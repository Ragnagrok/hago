# Holds

The bank now lets an account keep money aside for a while, as a card payment that is not yet charged: a **hold**. What
SPEC.md says goes on holding, with these changes. Requests on holds, and holds that end by themselves, come at the same
time as everything else, and the rule is the same: every answer as if one after another, in some order.

| Request | Answer |
| --- | --- |
| `POST /accounts/ID/hold?amount=N&ms=T` | `201` and the id of the hold, a number: 1 for the first hold of the run, then 2, and so on. `409` `insufficient` if N is more than what is available |
| `POST /holds/H/capture?to=B` | `200` `ok`: the N of the hold leaves its account and arrives in B, at once, and the hold ends |
| `POST /holds/H/release` | `200` `ok`: the hold ends, and its money is available again |
| `GET /holds/H` | `200` and `active`, `captured`, `released` or `expired` |

- **What is available** in an account is its balance less its active holds. A withdraw, a transfer from it and a new hold
  can only take what is available: more is `409` `insufficient`. The balance is still all of it, with the holds: `GET
  /total` does not change when a hold is made or ends without a capture.
- **A hold that is not captured or released within T milliseconds expires:** it ends, and its money is available again.
  T is from 1 to 60000. A hold ends once, in one of the three ways: a capture or a release of a hold that has ended, as a
  hold that has just expired, is `410` `ended`, and changes nothing.
- `GET /accounts/ID` answers `balance B available A`.
- `GET /stats` answers `deposits D withdrawals W transfers T holds H captures C releases R expired E`: holds that were made
  (`201`), captures and releases answered `200`, and holds that expired.
- A hold whose id is not a number of a hold that was made: `404` `no hold`. A capture to an account that is not there:
  `404` `no account`; to the account of the hold itself: `400` `same account`.
- T missing or not from 1 to 60000: `400` `bad ms`, after a bad amount and before no account.
- For a capture, the first of these says the answer: no hold, bad id, same account, no account, ended.
