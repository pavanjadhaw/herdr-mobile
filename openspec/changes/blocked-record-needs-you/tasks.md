## 1. Needs you from a blocked record

- [x] 1.1 `FleetAgent.status`/`waitsOnRecord`: a blocked record makes a resting agent blocked; AttentionSet, notifier, board rows, fleet order and machine rows read it
  verify: cd app && flutter test test/work_records_test.dart
- [x] 1.2 The card shows the record's `next` with Reply and no answer chips; the notification body carries the question
- [x] 1.3 Work sheet and rows say `needs you` for a blocked record
- [ ] 1.4 S23: a blocked scratch record shows in Needs you with its question, and leaves it once its agent works
