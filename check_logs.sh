#!/bin/bash
log show --predicate 'process == "BetterHangul"' --last 15m > pritype_logs.txt
log show --predicate 'eventMessage CONTAINS "BetterHangul"' --last 15m >> pritype_logs.txt
grep -i "quarantine\|amfi\|crash\|killed\|prevent\|error\|fail" pritype_logs.txt | head -n 20
