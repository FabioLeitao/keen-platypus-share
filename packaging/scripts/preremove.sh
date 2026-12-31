#!/bin/sh
# Python writes bytecode next to the module when root runs a kp-* command. The
# package manager does not own those files and would leave the directory behind.
rm -rf -- /usr/lib/keen-platypus/pywrap/src/keen_platypus/__pycache__
