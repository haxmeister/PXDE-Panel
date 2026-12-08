use v5.36;
use Test::More;
BEGIN {
    plan skip_all => 'Set PXDE_PANEL_TEST_WINDOW=1 for launcher integration'
        unless $ENV{PXDE_PANEL_TEST_WINDOW};
    plan skip_all => 'Service refuses root' if !$< || !$>;
    eval { require PXDE::Service::Server; require PXDE::Panel::Launcher; require Linux::Event::Loop; 1 }
        or do { die $@ if $ENV{PXDE_PANEL_REQUIRE_SERVICE}; plan skip_all => 'Install service and launcher' };
}
use File::Temp qw(tempdir);
use Time::HiRes qw(time);
use lib 't/lib';
use PanelTestServer;
my $xvfb = PanelTestServer->start;
local $ENV{DISPLAY} = $xvfb->display;
local $ENV{SDL_VIDEO_DRIVER} = 'x11';
local $ENV{LIBGL_ALWAYS_SOFTWARE} = 1;
my $dir = tempdir(CLEANUP => 1);
chmod 0700, $dir or die $!;
my $loop = Linux::Event::Loop->new;
my $server = PXDE::Service::Server->new(loop=>$loop,runtime_dir=>$dir,x11=>0);
my $ctx = RmlUi::open_window(title=>'Panel',width=>640,height=>36);
my $launcher = PXDE::Panel::Launcher->new(loop=>$loop,runtime_dir=>$dir);
my $first = $launcher->ui->window->native_handle->{window};
ok !$launcher->ui->window->is_visible, 'launcher starts hidden';
my $deadline = time + 15;
while ($launcher->state eq 'loading' && time < $deadline) { $loop->run_once(20) }
is $launcher->state, 'ready', 'model loads asynchronously';
$launcher->toggle;
ok $launcher->ui->window->is_visible, 'toggle opens launcher';
ok $ctx->window->is_visible, 'panel stays visible';
$launcher->toggle;
ok !$launcher->ui->window->is_visible, 'toggle hides launcher';
$launcher->toggle;
is $launcher->ui->window->native_handle->{window}, $first, 'reopen keeps native window';
$launcher->ui->context->_test_push_event('close');
RmlUi::pump_events(256);
$launcher->tick;
ok !$launcher->ui, 'close request only destroys launcher window';
ok $ctx->is_valid, 'panel remains valid';
$launcher->toggle;
ok $launcher->ui->window->is_visible, 'can reopen after WM close';
$launcher->close;
ok $ctx->is_valid, 'panel still valid after launcher cleanup';
$ctx->window->close;
$server->close;
done_testing;
