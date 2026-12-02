#!/bin/sh
# plan-0011 S4: a private selvedge-remote server serving the address form,
# as plan-0008's start-server.sh (a copy of its selvedge tree, ASDF pinned
# to the afl-compose worktree's cl-xml-vocabularies, read only), with this
# plan's own fasl cache. Listens on 127.0.0.1:7360; the emulator reaches it
# through adb reverse.
S=$HOME/play/swift-android/server/selvedge
cd $S
export PATH=/opt/homebrew/bin:$PATH
export XDG_CONFIG_HOME=$HOME/play/remote-gate/config
export CL_SOURCE_REGISTRY="$HOME/play/remote-gate/wt/afl-compose//:$S//:"
export ASDF_OUTPUT_TRANSLATIONS="/:$HOME/play/swift-android/server/fasl-cache/"
export SELVEDGE_FORM=$S/tmp-forms/address.xhtml
exec sbcl --dynamic-space-size 4096 --disable-debugger --load selvedge-remote/run-demo.lisp
