# PXDE direction

PXDE targets a complete X11 desktop environment with independently runnable
components, using Perl for application and desktop policy and native code
where needed for performance or system interfaces.

## Boundaries

- Panel: document, widgets, layout, lifecycle.
- Desktop integration: X11 connections, atoms, EWMH operations, eventual
  window/workspace and monitor event subscriptions. Keep protocol details
  outside views and widget logic.
- Shared libraries: use Linux::Event and RmlUi as general-purpose upstream
  libraries. Introduce PXDE-specific shared modules only when there is a
  real second consumer.
- Future session: session startup, settings, desktop background, notification
  service and window manager are separate responsibilities. The panel must
  not assume that it owns the X server or window manager.

Use standard X11/EWMH and freedesktop protocols for interoperability with
XFCE4 today and a future PXDE session. Do not introduce a custom IPC bus,
plugin framework, configuration daemon or session manager merely to support
the first panel window.

## Next checkpoints

1. Validate dock placement/reservation and clean teardown in XFCE4.
2. Native window and pre-map configuration are implemented on development
   branches; verify them in XFCE4. Improve SDL wake integration; measure idle cost.
3. Add window/workspace subscriptions and first taskbar/workspace widgets.
4. Add application launching and shared configuration/theming as needed.
