use v5.36;
use Test::More;
BEGIN {
    plan skip_all => 'Set PXDE_PANEL_TEST_WINDOW=1 for service shutdown tests'
        unless $ENV{PXDE_PANEL_TEST_WINDOW};
    plan skip_all => 'Service refuses root' if !$< || !$>;
    eval { require PXDE::Service::Server; require PXDE::XCB;
        require PXDE::Panel::Launcher; require PXDE::Panel::SessionMenu;
        require Linux::Event::Loop; 1 }
        or do { die $@ if $ENV{PXDE_PANEL_REQUIRE_SERVICE}; plan skip_all => 'Install service and launcher' };
}
use File::Temp qw(tempdir tempfile);
use File::Path qw(make_path);
use Time::HiRes qw(time);
use POSIX qw(WNOHANG);
use lib 't/lib';
use PanelTestServer;
my $xvfb = PanelTestServer->start;
local $ENV{DISPLAY} = $xvfb->display;
local $ENV{LIBGL_ALWAYS_SOFTWARE} = 1;
my $dir = tempdir(CLEANUP=>1);
chmod 0700, $dir or die $!;
local $ENV{XDG_RUNTIME_DIR} = $dir;
my $data = "$dir/data";
make_path("$data/applications", "$data/icons");
my $x = PXDE::XCB->new;
my $root = $x->screen->{root};
$x->change_property($root,$x->intern_atom('_NET_CLIENT_LIST'),33,32,'');
my $loop = Linux::Event::Loop->new;
my $server = PXDE::Service::Server->new(loop=>$loop,runtime_dir=>$dir,x11=>1,
    catalog_options=>{data_dirs=>[$data]},icon_options=>{paths=>["$data/icons"],theme=>'hicolor'});
my $child;
END { if ($child) { kill 'KILL', $child; waitpid $child, 0 } }
for my $sig (qw(INT TERM)) {
    my ($log,$log_path) = tempfile(UNLINK=>1);
    open my $reader, '<', $log_path or die $!;
    my $pid = fork;
    die "fork: $!" unless defined $pid;
    if (!$pid) {
        open STDOUT, '>&', $log or POSIX::_exit(125);
        open STDERR, '>&', $log or POSIX::_exit(125);
        # Open both extra windows in the actual panel process before signaling.
        exec $^X, (map {'-I'.$_} grep {!ref} @INC), '-e', q{
            use v5.36;
            use PXDE::Panel;
            use PXDE::Panel::Launcher;
            use PXDE::Panel::SessionMenu;
            $| = 1;
            my $launcher_new = \&PXDE::Panel::Launcher::new;
            my $menu_new = \&PXDE::Panel::SessionMenu::new;
            no warnings 'redefine';
            *PXDE::Panel::Launcher::new = sub {
                my $obj = $launcher_new->(@_);
                $obj->toggle;
                say 'launcher ', $obj->ui->window->native_handle->{window};
                return $obj;
            };
            *PXDE::Panel::SessionMenu::new = sub {
                my $obj = $menu_new->(@_);
                $obj->toggle;
                say 'menu ', $obj->context->window->native_handle->{window};
                return $obj;
            };
            PXDE::Panel->new(service=>1,launcher=>1,session_menu=>1,reserve=>0)->run;
        } or POSIX::_exit(126);
    }
    $child = $pid;
    my ($panel,$launcher,$menu,$status);
    my $deadline = time + 20;
    while (time < $deadline) {
        $loop->run_once(20);
        for my $win ($x->query_tree($root)->{children}->@*) {
            my $type = eval { $x->get_property($win,$x->intern_atom('_NET_WM_WINDOW_TYPE')) };
            next unless $type && $type->{format} == 32;
            $panel = $win if grep {$_ == $x->intern_atom('_NET_WM_WINDOW_TYPE_DOCK')} unpack 'L*',$type->{value};
        }
        seek $reader,0,0;
        my $output = do {local $/; <$reader>} // '';
        ($launcher) = $output =~ /^launcher (\d+)$/m;
        ($menu) = $output =~ /^menu (\d+)$/m;
        if (waitpid($pid,WNOHANG)==$pid) { $status=$?; $child=undef; last }
        last if $panel && $launcher && $menu;
    }
    ok $panel && $launcher && $menu, "SIG$sig: panel and both extra windows created";
    if ($child && $panel && $launcher && $menu) {
        kill $sig,$pid;
        $deadline = time + 8;
        while (time < $deadline) {
            $loop->run_once(20);
            if (waitpid($pid,WNOHANG)==$pid) { $status=$?; $child=undef; last }
        }
    }
    is $status,0,"SIG$sig: panel exits normally";
    my %remaining = map {$_=>1} $x->query_tree($root)->{children}->@*;
    ok $panel && !$remaining{$panel},"SIG$sig: dock removed";
    ok $launcher && !$remaining{$launcher},"SIG$sig: launcher removed";
    ok $menu && !$remaining{$menu},"SIG$sig: session menu removed";
    ok kill(0,$server->desktop_pid),"SIG$sig: shared service worker still running";
    if ($child) { kill 'KILL',$child; waitpid $child,0; $child=undef }
    if (!defined($status) || $status != 0) { seek $reader,0,0; diag do {local $/; <$reader>} }
}
$server->close;
my $deadline = time + 8;
$loop->run_once(20) until $server->desktop_reaped || time >= $deadline;
ok $server->desktop_reaped,'test service worker reaped';
$x->close;
done_testing;
