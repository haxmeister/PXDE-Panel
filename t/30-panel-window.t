use v5.36;
use Test::More;
use Time::HiRes qw(time sleep);
use File::Temp qw(tempfile tempdir);
use File::Path qw(make_path);
use File::Copy qw(copy);
use File::Basename qw(dirname);
use POSIX qw(WNOHANG);
use MIME::Base64 qw(encode_base64);
use PXDE::Panel::View;
BEGIN {
    plan skip_all => 'Set PXDE_PANEL_TEST_WINDOW=1 for the SDL/OpenGL lifecycle test'
        unless $ENV{PXDE_PANEL_TEST_WINDOW};
    require PXDE::XCB;
    require RmlUi;
    require PXDE::X11::Client;
}
use lib 't/lib';
use PanelTestServer;
my $server = PanelTestServer->start;
local $ENV{DISPLAY} = $server->display;
local $ENV{LIBGL_ALWAYS_SOFTWARE} = 1;
my $x = PXDE::XCB->new;
my $root = $x->screen->{root};
# A managed but empty desktop lets the panel launch its worker normally.
$x->change_property($root, $x->intern_atom('_NET_CLIENT_LIST'), 33, 32, '');
my $child;
END { if ($child) { kill 'KILL', $child; waitpid $child, 0 } }
local $ENV{PXDE_THEME_DIR};
delete $ENV{PXDE_THEME_DIR};
my $default_path = PXDE::Panel::View->document_path;
for my $mode (qw(TERM INT failure theme)) {
    local $ENV{PXDE_THEME_DIR};
    my $theme;
    if ($mode eq 'theme') {
        $theme = tempdir(CLEANUP => 1);
        make_path("$theme/panel");
        for my $file (qw(panel.rml panel.rcss)) {
            copy(dirname($default_path)."/$file", "$theme/panel/$file") or die $!;
        }
        $ENV{PXDE_THEME_DIR} = $theme;
    }
    my $failure = $mode eq 'failure';
    my ($log) = tempfile(UNLINK => 1);
    my $pid = fork;
    die "fork: $!" unless defined $pid;
    if (!$pid) {
        open STDOUT, '>&', $log or POSIX::_exit(125);
        open STDERR, '>&', $log or POSIX::_exit(125);
        my @cmd = ('bin/pxde-panel', '--no-reserve');
        if ($failure) {
            # Inject a graphical exception after startup without a production test hook.
            @cmd = ('-e', q{
                use PXDE::Panel;
                require RmlUi;
                my $render = \&RmlUi::Context::render;
                my $frames = 0;
                no warnings 'redefine';
                *RmlUi::Context::render = sub {
                    die "Intentional render failure\n" if ++$frames > 10;
                    $render->(@_);
                };
                PXDE::Panel->new(reserve => 0)->run;
            });
        }
        exec $^X, (map { '-I' . $_ } grep { !ref } @INC), @cmd or POSIX::_exit(126);
    }
    $child = $pid;
    my ($panel, $worker);
    my $deadline = time + 20;
    while (time < $deadline) {
        for my $win ($x->query_tree($root)->{children}->@*) {
            my $type = eval { $x->get_property($win, $x->intern_atom('_NET_WM_WINDOW_TYPE')) };
            next unless $type && $type->{format} == 32;
            $panel = $win if grep { $_ == $x->intern_atom('_NET_WM_WINDOW_TYPE_DOCK') }
                unpack 'L*', $type->{value};
        }
        if (open my $fh, '<', "/proc/$pid/task/$pid/children") {
            my $children = <$fh> // '';
            ($worker) = $children =~ /(\d+)/;
        }
        last if $panel && $worker;
        if (waitpid($pid, WNOHANG) == $pid) { $child = undef; last }
        sleep 0.05;
    }
    ok $panel, 'real SDL/OpenGL panel maps as a dock';
    ok $worker, 'panel launches separate desktop worker';
    my $status;
    if ($panel && $worker) {
        my $hints = $x->get_property($panel, $x->intern_atom('WM_HINTS'));
        is((unpack 'L*', $hints->{value})[1], 0, 'SDL panel input hint stays false after map');
        if ($theme) {
            # Wait for the child to set up its inotify monitor. The panel
            # creates its worker before installing the monitor.
            sleep 0.4;
            my $path = "$theme/panel/panel.rml";
            open my $in, '<', $path or die $!;
            my $source = do { local $/; <$in> };
            close $in;
            sub save_theme ($path, $text) {
                open my $out, '>', "$path.tmp" or die $!;
                print {$out} $text;
                close $out or die $!;
                rename "$path.tmp", $path or die $!;
            }
            sub logged ($fh, $regex) {
                open my $reader, '<', '/proc/self/fd/' . fileno($fh) or die $!;
                my $deadline = time + 5;
                while (time < $deadline) {
                    seek $reader, 0, 0;
                    my $text = do { local $/; <$reader> } // '';
                    return 1 if $text =~ $regex;
                    sleep 0.05;
                }
                return 0;
            }
            my $bad = $source;
            $bad =~ s/id="clock"/id="missing-clock"/;
            save_theme($path, $bad);
            ok logged($log, qr/Panel theme reload failed: Panel theme is missing #clock/),
                'bad theme rejected without stopping panel';
            ok kill(0,$pid), 'panel still running';
            save_theme($path, $source);
            ok logged($log, qr/Panel theme reloaded/), 'corrected theme reloaded';
            ok scalar(grep { $_ == $panel } $x->query_tree($root)->{children}->@*),
                'same native panel window after reload';
        }
        kill($theme ? 'TERM' : $mode, $pid) unless $failure;
        $deadline = time + 8;
        while (time < $deadline) {
            if (waitpid($pid, WNOHANG) == $pid) { $status = $?; $child = undef; last }
            sleep 0.05;
        }
        if ($failure) { ok defined($status) && $status != 0, 'graphical exception exits with failure' }
        else { is $status, 0, "SIG$mode exits cleanly" }
        ok !kill(0, $worker), 'worker gone before panel exits';
        ok !grep($_ == $panel, $x->query_tree($root)->{children}->@*), 'native window destroyed';
    }
    seek $log, 0, 0;
    my $output = do { local $/; <$log> };
    # RmlUi reports successful bundled-font loads at info level on stderr.
    $output =~ s/^Loaded font face 'LatoLatin' \[[^\n]+\] from '[^\n]+LatoLatin-[^\n]+\.ttf'\.\n//mg;
    # SVG support also reports successful initialization at info level.
    $output =~ s/^SVG plugin initialised\.\r?\n//mg;
    if ($theme) {
        $output =~ s/^Panel theme reload failed: Panel theme is missing #clock\r?\n//mg;
        $output =~ s/^Panel theme reloaded\r?\n//mg;
    }
    if ($failure) { is $output, "Intentional render failure\n", 'original graphical error survives cleanup' }
    else {
        diag $output if length($output // '');
        ok !length($output // ''), 'no native warnings or runtime errors';
    }
}
$x->close;

# Exercise the real native renderer and delegated task click on an image.
local $ENV{SDL_VIDEO_DRIVER} = 'x11';
my $ctx = RmlUi::open_window(title => 'Panel icon test', width => 800, height => 36, hidden => 1);
my $doc = $ctx->load_document_from_string(PXDE::Panel::View->document);
my @actions;
my $view = PXDE::Panel::View->new(document => $doc,
    on_action => sub (@args) { push @actions, \@args },
    register_image => sub (@args) { RmlUi::set_image_rgba(@args) },
    remove_image => sub ($name) { RmlUi::remove_image($name) });
my $desktop = { managed => 1, current_workspace => 0, workspace_count => 1,
    workspace_names => ['Main'], windows => [{
        xid => 42, workspace => 0, title => 'Icon test',
        icon => { width => 16, height => 16,
            rgba_base64 => encode_base64(pack('C4', 200, 100, 0, 128) x 256, '') },
    }] };
$view->render($desktop);
$doc->show;
ok $ctx->update, 'layout real icon';
my $image = $doc->get_element_by_id('task-42')->child(0);
is $image->tag_name, 'img', 'task has native image element';
is_deeply [$image->client_size], [16, 16], 'task image dimensions';
ok $ctx->render, 'render icon texture';
$image->dispatch_event('click', { button => 0 });
is_deeply $actions[-1], ['activate_window', 42], 'click on icon activates task';
$desktop->{windows}[0]{icon}{rgba_base64} = encode_base64(pack('C4', 0, 255, 0, 255) x 256, '');
$view->render($desktop);
ok $ctx->update && $ctx->render, 'replace icon in reused slot';
delete $desktop->{windows}[0]{icon};
$view->render($desktop);
ok $ctx->update && $ctx->render, 'render fallback after icon removal';
ok !RmlUi::remove_image('panel-icon-0'), 'view released retired image';
$doc->close;
$ctx->update;
RmlUi::shutdown();
done_testing;
