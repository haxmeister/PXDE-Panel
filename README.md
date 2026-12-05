# PXDE Panel

The first component of PXDE, a predominantly Perl desktop environment for Linux and X11.

This is a development prototype, not a replacement for an existing panel yet.

## Install and try

Requires Perl 5.36+, an X11 session, Linux::Event, RmlUi (SDL3/OpenGL backend),
and X11::Protocol. Install the system development dependencies for those
distributions if they are not already available.

PXDE Panel requires RmlUi 0.04 or newer for native window control.
If 0.04 is not yet on CPAN, build and install it from the main branch of
https://github.com/haxmeister/perl-RmlUi before installing the panel.

    cpanm --installdeps .
    perl Makefile.PL
    make test
    perl -Ilib bin/pxde-panel --edge top --no-reserve

Stop with Ctrl+C in the terminal. Once installed, run pxde-panel directly.

The default is a 36-pixel panel along the bottom edge of the X screen with
EWMH work-area reservation enabled. Choose a free edge in XFCE4; use
--no-reserve for the first test or while another panel occupies that edge.

    perl -Ilib bin/pxde-panel --edge top --height 36

## First checkpoint

- Native RmlUi window with a small PXDE label and clock.
- X11 dock type, decoration hint, desktop/state requests and EWMH struts.
- Linux::Event owns application scheduling.
- Top/bottom placement and optional reservation.

## Architecture

The panel owns its lifecycle, its document/view, and panel geometry. X11
protocol details are isolated in PXDE::Panel::X11 so they can be extracted
into a reusable PXDE desktop integration library when a second component
needs them. RmlUi remains a general-purpose library, not a PXDE dependency
in reverse. Widget logic will remain Perl; styles use RML/RCSS.

The panel opens a hidden, borderless SDL window through the extended RmlUi
API, obtains its XID directly, sets EWMH dock properties before the initial
map, then shows the window. No title lookup is needed. A 50 ms Linux::Event
timer still pumps and renders the SDL UI until wake-driven integration is
available. Native placement and window-manager behavior need desktop testing.

The panel spans a single X root screen, not individual RandR monitors.
Live display reconfiguration, plugin APIs, configuration persistence,
window task lists, workspaces, launchers and trays are intentionally
deferred.

## XFCE4 acceptance test

1. Run on a free top or bottom edge, first with --no-reserve.
2. Confirm the panel is visible, correctly positioned and undecorated.
3. Verify that it is absent from the taskbar and pager and remains visible
   on another workspace. The clock should update across a minute boundary.
4. Restart with reservation enabled. Maximize a normal window: it should
   respect the panel's edge. Inspect the panel with xprop if necessary.
5. Stop the process with Ctrl+C; the panel and reservation should disappear.
6. Repeat on the opposite edge.

Window manager behavior is not guaranteed until these checks pass under XFCE4.
The unit tests only cover geometry, option validation and view basics.
