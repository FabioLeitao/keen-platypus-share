#!/usr/bin/env bash
# Harness env contract (keen-platypus#50, #115, #137).
#
# Canonical argv assembly is fpc/common/kpharnessinvoke.pas — FillHarnessArgv /
# InvokeHarness. Stage 4.5 does not source this file. Do not assemble the
# default harness binary name plus its subcommand here (or in Layer A / stage45).
#
# Env (read by the FPC unit):
#   KP_HARNESS_CMD              executable name (FPC default matches the usual harness)
#   KP_HARNESS_EXEC_SUBCOMMAND  first argument after the executable
