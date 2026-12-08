package PXDE::Panel;
use v5.36;
use Carp qw(croak);
use POSIX qw(SIGINT SIGTERM);
use File::Basename qw(dirname);
use Time::HiRes qw(clock_gettime CLOCK_MONOTONIC);
use PXDE::Panel::Geometry;
use PXDE::Panel::View;

our $VERSION = '0.02';

sub new ($class, %arg) {
    my %opt = (edge => 'bottom', height => 36, reserve => 1, service => 0, %arg);
    $opt{launcher} //= $opt{service};
    $opt{session_menu} //= $opt{service} && grep { $_ eq 'PXDE' } split /:/, ($ENV{XDG_CURRENT_DESKTOP} // '');
    croak 'The session menu requires service mode' if $opt{session_menu} && !$opt{service};
    croak 'The launcher requires service mode' if $opt{launcher} && !$opt{service};
    croak 'Unknown panel option' if grep { !/\A(?:edge|height|reserve|service|launcher|session_menu)\z/ } keys %opt;
    croak 'Edge must be top or bottom' unless $opt{edge} eq 'top' || $opt{edge} eq 'bottom';
    croak 'Height must be a positive integer' unless $opt{height} =~ /\A[1-9][0-9]*\z/;
    return bless \%opt, $class;
}

sub run ($self) {
    croak 'An X11 DISPLAY is required' unless $ENV{DISPLAY};
    # SDL must create an X11 window, including in a mixed session.
    local $ENV{SDL_VIDEO_DRIVER} = 'x11';
    require RmlUi;
    RmlUi->VERSION('0.06');
    die "RmlUi with in-memory image support is required\n"
        unless RmlUi->can('set_image_rgba') && RmlUi->can('remove_image');
    require Linux::Event;
    Linux::Event->VERSION('0.122');
    require Linux::Event::Loop;
    require Linux::Event::Kernel::Timer;
    require Linux::Event::Kernel::Signal;
    require PXDE::Panel::X11;
    my $desktop_class;
    if ($self->{service}) {
        require PXDE::Panel::Remote;
        $desktop_class='PXDE::Panel::Remote';
    } else {
        require PXDE::X11::Client;
        PXDE::X11::Client->VERSION('0.005');
        $desktop_class='PXDE::X11::Client';
    }
    require PXDE::Panel::Launcher if $self->{launcher};
    require PXDE::Panel::SessionMenu if $self->{session_menu};
    my ($dock, $ctx, $loop, $frame, $clock, $desktop, $launcher, $session_menu, $signal, $theme_monitor);
    my ($panel_due, $menu_due);
    my $toggle_session = 0;
    my $toggle_launcher = 0;
    my ($state, $view);
    my $status = 'Connecting to desktop...';
    my $closing = 0;
    my $dirty = 0;
    my $quit = 0;
    # Watch signals before SDL can start native threads. They inherit the
    # blocked signal mask, so the main loop receives the shutdown request.
    my $ok = eval {
        $loop = Linux::Event::Loop->new;
        $signal = Linux::Event::Kernel::Signal->new(
            loop => $loop, signals => [SIGINT, SIGTERM],
            on_signal => sub ($watch, $number, $count) {
                $quit = 1;
                $watch->loop->stop unless $closing;
            });
        $dock = PXDE::Panel::X11->new;
        my $g = $dock->geometry(edge => $self->{edge}, height => $self->{height});
        $ctx = RmlUi::open_window(title => 'PXDE Panel',
            width => $g->{width}, height => $g->{height},
            x => $g->{x}, y => $g->{y},
            resizable => 0, borderless => 1, hidden => 1);
        my $window = $ctx->window or die "No native RmlUi window\n";
        my $native = $window->native_handle;
        die "RmlUi did not provide an X11 window ID\n"
            unless $native->{platform} eq 'x11' && $native->{window};
        $dock->configure_dock($native->{window}, $g, $self->{reserve});
        $dock->close;
        # No direct XCB connection remains when the application loop starts.
        my $path = PXDE::Panel::View->document_path;
        my $load_document = sub {
            my $doc = $ctx->load_document_from_string(
                PXDE::Panel::View->document(path => $path, launcher => $self->{launcher}, session_menu => $self->{session_menu}), $path)
                or die "Cannot load panel document\n";
            my $ok = eval {
                my @required = (qw(tasks workspaces clock),
                    ($self->{launcher} ? 'launcher' : ()), ($self->{session_menu} ? 'session' : ()));
                for my $id (@required) {
                    die "Panel theme is missing #$id\n" unless $doc->get_element_by_id($id);
                }
                1;
            };
            unless ($ok) { my $error = $@; $doc->close; die $error }
            return $doc;
        };
        my $doc = $load_document->();
        my %view_args = (
            register_image => sub (@args) { RmlUi::set_image_rgba(@args) },
            remove_image => sub ($name) { RmlUi::remove_image($name) },
            on_session => $self->{session_menu} ? sub { ++$toggle_session } : undef,
            on_launcher => $self->{launcher} ? sub { ++$toggle_launcher } : undef,
            on_action => sub ($method, @args) {
                return unless $desktop && $desktop->state eq 'ready';
                # Stale window IDs and WM rejection are reported asynchronously.
                eval { $desktop->$method(@args); 1 }
                    or warn "Desktop request failed: $@";
            });
        $view = PXDE::Panel::View->new(document => $doc, %view_args);
        $view->render(undef, $status);
        my $last;
        my $update_clock = sub {
            my $text = PXDE::Panel::View->clock_text;
            if (!defined($last) || $last ne $text) {
                $doc->get_element_by_id('clock')->set_inner_rml($text);
                $last = $text;
            }
        };
        $update_clock->();
        $doc->show;
        $ctx->update or die "RmlUi update failed\n";
        $window->show;
        $ctx->render or die "RmlUi render failed\n";

        $desktop = $desktop_class->new(loop => $loop,
            on_change => sub ($client, $snapshot) { $state = $snapshot; $dirty = 1 },
            on_result => sub ($client, $result) {
                warn "Desktop request $result->{id}: $result->{error}\n"
                    if !$closing && $result->{status} ne 'sent';
            },
            on_error => sub ($client, $error) {
                $state = undef;
                $status = 'Desktop unavailable';
                $dirty = 1;
                warn $error unless $closing;
            });
        if ($self->{launcher}) {
            my $available = $g->{screen_height} - $g->{height};
            my $h = $available < 500 ? $available : 500;
            my $w = $g->{width} < 580 ? $g->{width} : 580;
            my $y = $self->{edge} eq 'bottom' ? $g->{y} - $h : $g->{height};
            $launcher = PXDE::Panel::Launcher->new(loop => $loop,
                width => $w, height => $h, x => 0, y => $y,
                borderless => 1, resizable => 0,
                configure => sub ($window) {
                    my $x11 = PXDE::Panel::X11->new;
                    $x11->configure_launcher($window->native_handle->{window});
                    $x11->close;
                });
        }
        if ($self->{session_menu}) {
            my $available = $g->{screen_height} - $g->{height};
            my $h = $available < 176 ? $available : 176;
            my $w = $g->{width} < 320 ? $g->{width} : 320;
            my $y = $self->{edge} eq 'bottom' ? $g->{y} - $h : $g->{height};
            $session_menu = PXDE::Panel::SessionMenu->new(width=>$w,height=>$h,
                x=>$g->{width}-$w,y=>$y,configure=>sub ($window) {
                    my $x11 = PXDE::Panel::X11->new;
                    $x11->configure_launcher($window->native_handle->{window});
                    $x11->close;
                });
        }
        # Only custom-theme sessions watch the files; never poll the filesystem.
        if (defined $ENV{PXDE_THEME_DIR}) {
            require Linux::Event::Kernel::Inotify;
            $theme_monitor = Linux::Event::Kernel::Inotify->new(loop => $loop,
                on_overflow => sub {
                    $panel_due = clock_gettime(CLOCK_MONOTONIC) + 0.1;
                    $menu_due = $panel_due if $session_menu;
                });
            my $watch_component = sub ($component, $file, $mark) {
                my $changed = sub ($event) {
                    my $name = $event->name // '';
                    $mark->() if $name eq "$component.rml" || $name eq "$component.rcss"
                        || $name =~ /\A[A-Za-z0-9_.-]+\.svg\z/;
                };
                $theme_monitor->watch(dirname($file), only_dir => 1,
                    on_close_write => $changed, on_moved_to => $changed,
                    on_delete => $changed, on_moved_from => $changed);
            };
            $watch_component->('panel', $path, sub { $panel_due = clock_gettime(CLOCK_MONOTONIC) + 0.1 });
            if ($session_menu) {
                $watch_component->('session-menu', PXDE::Panel::View->document_path('session-menu'),
                    sub { $menu_due = clock_gettime(CLOCK_MONOTONIC) + 0.1 });
            }
        }
        my $reload_panel = sub {
            my ($candidate, $next_view);
            my $ok = eval {
                $candidate = $load_document->();
                # The existing image pool belongs to the panel context.
                # Reuse it with the exact snapshot already rendered by the old view.
                $next_view = PXDE::Panel::View->new(document => $candidate, %view_args,
                    images => $view->{images});
                $next_view->render($view->{state}, $status);
                $candidate->get_element_by_id('clock')->set_inner_rml(PXDE::Panel::View->clock_text);
                $candidate->show;
                $ctx->update or die "Panel theme update failed\n";
                1;
            };
            unless ($ok) {
                my $error = $@;
                $candidate->close if $candidate;
                warn "Panel theme reload failed: $error";
                return;
            }
            $doc->close;
            ($doc, $view) = ($candidate, $next_view);
            undef $last;
            warn "Panel theme reloaded\n";
            return;
        };
        # One SDL event pump handles both native windows. Keep the existing
        # frame timer for this checkpoint; no extra event loop or thread.
        $frame = Linux::Event::Kernel::Timer->new(loop => $loop, every => 0.05,
            on_timer => sub ($timer) {
                if (defined $panel_due && clock_gettime(CLOCK_MONOTONIC) >= $panel_due) {
                    undef $panel_due;
                    $reload_panel->();
                }
                # Apply snapshots before accepting clicks, outside RmlUi callbacks.
                if ($dirty) {
                    $view->render($state, $status);
                    $dirty = 0;
                }
                RmlUi::pump_events(256);
                if ($quit || $window->close_requested) {
                    $loop->stop;
                    return;
                }
                if ($launcher) {
                    $launcher->tick;
                    if ($toggle_launcher % 2) {
                        $session_menu->hide if $session_menu;
                        $launcher->toggle;
                    }
                    $toggle_launcher = 0;
                }
                if ($session_menu) {
                    $session_menu->tick;
                    if (defined $menu_due && clock_gettime(CLOCK_MONOTONIC) >= $menu_due) {
                        undef $menu_due;
                        eval { $session_menu->reload_theme; 1 } or warn "Session menu theme reload failed: $@";
                    }
                    if ($toggle_session % 2) {
                        $launcher->ui->hide if $launcher && $launcher->ui && $launcher->ui->window->is_visible;
                        $session_menu->toggle;
                    }
                    $toggle_session = 0;
                }
                $ctx->update or die "RmlUi update failed\n";
                $ctx->render or die "RmlUi render failed\n";
            });
        $clock = Linux::Event::Kernel::Timer->new(loop => $loop, every => 1,
            on_timer => sub ($timer) { $update_clock->() });
        $loop->run;
        1;
    };
    my $error = $@;
    $closing = 1;
    # Always try every cleanup step, even after an earlier failure.
    # Remove visible windows before waiting for the private worker.
    my @cleanup_errors;
    for my $cleanup (
        sub { $frame->cancel if $frame },
        sub { $theme_monitor->close if $theme_monitor },
        sub { $clock->cancel if $clock },
        sub { $session_menu->close if $session_menu },
        sub { $launcher->close if $launcher },
        sub { RmlUi::shutdown() if RmlUi::is_initialized() },
        sub { $dock->close if $dock },
        sub { $self->_close_desktop($desktop, $loop) if $desktop },
        sub { $signal->cancel if $signal },
    ) {
        eval { $cleanup->(); 1 } or push @cleanup_errors, $@;
    }
    die $error unless $ok;
    die join('', @cleanup_errors) if @cleanup_errors;
    return;
}
# Keep driving the loop after close: the client owns timeout escalation and reaping.
sub _close_desktop ($self, $desktop, $loop) {
    $desktop->close;
    $loop->run_for(0.05) until $desktop->is_reaped;
}
1;

__END__

=head1 NAME

PXDE::Panel - X11 desktop panel for PXDE

=head1 SYNOPSIS

    use PXDE::Panel;

    PXDE::Panel->new(
        edge    => 'bottom',
        height  => 36,
        reserve => 1,
        service => 1,
    )->run;

=head1 DESCRIPTION

The panel shows open application windows, workspaces, application icons
and a clock. Click a task to switch to its window, minimize it, or bring
it back. Click a workspace name to switch workspaces.

You need Linux, X11, Perl 5.36 or newer, Linux::Event 0.122 or newer, RmlUi 0.06 or newer,
PXDE::XCB and PXDE::X11 0.005 or newer. The shared service mode also needs PXDE::Service 0.002 or newer.
Install PXDE::Launcher to use the Applications button in service mode.

=head1 METHODS

=head2 new(%options)

Make a panel without opening its window. C<edge> is C<top> or C<bottom>
(default C<bottom>). C<height> is the height in pixels (default 36).
Set C<reserve> to 0 to leave the desktop's usable area unchanged.
It defaults to 1, which asks the window manager to reserve space.

Set C<service> to 1 to use the running shared PXDE service instead of
a private X11 worker. The default is 0. Service mode also enables the
Applications button by default. Set C<launcher> to 0 to hide the button
and skip the extra window. The launcher shares the panel's event loop;
it uses the shared service to find and start apps.

C<session_menu> enables a Session button and logout confirmation. By
default it is enabled only in service mode with PXDE in
XDG_CURRENT_DESKTOP. Set it to 0 to disable it, or to 1 for an isolated
PXDE test session. Logout requires PXDE::Session and its private control
socket. Save your work before logging out.

=head2 run

Open the panel and run its event loop until it closes. The call returns
after cleanup. It may throw an error if startup or rendering fails.
Use Ctrl+C or SIGTERM to close the panel and its launcher and session
menu windows. Linux::Event handles both signals. The windows are removed
before waiting for worker cleanup. Service mode leaves the shared
service running.

=head1 COMMAND LINE

    pxde-panel --service
    pxde-panel --edge top --height 36 --no-reserve

Use C<--help> to see the available options. When testing inside another
desktop, choose a free edge and use C<--no-reserve> first.

=head1 LIMITS

The panel spans one X root screen. It does not yet provide a system tray,
settings editor or live screen resizing. If the service
fails, desktop controls are disabled and the clock remains visible.
Restart the panel to reconnect.

=head1 LICENSE

MIT. See the LICENSE file.

=cut
