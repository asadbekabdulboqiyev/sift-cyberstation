# Start the operator TUI automatically on the physical console (tty1).
if [ -x /usr/local/bin/audit-tui ] && [ "$(tty 2>/dev/null)" = "/dev/tty1" ] \
	&& [ -z "${AUDIT_TUI_RUNNING:-}" ]; then
	export AUDIT_TUI_RUNNING=1
	exec /usr/local/bin/audit-tui
fi
