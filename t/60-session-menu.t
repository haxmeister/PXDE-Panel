use v5.36;
use Test::More;
BEGIN {
    plan skip_all => 'Set PXDE_PANEL_TEST_WINDOW=1 for session menu tests' unless $ENV{PXDE_PANEL_TEST_WINDOW};
    require PXDE::Panel::SessionMenu;
    require PXDE::Panel::View;
}
use File::Temp qw(tempdir);
use Time::HiRes qw(time);
use lib 't/lib';
use PanelTestServer;
my $xvfb = PanelTestServer->start;
local $ENV{DISPLAY} = $xvfb->display;
local $ENV{SDL_VIDEO_DRIVER} = 'x11';
local $ENV{LIBGL_ALWAYS_SOFTWARE} = 1;
my $ctx = RmlUi::open_window(title=>'Panel',width=>640,height=>36);
my $doc = $ctx->load_document_from_string(PXDE::Panel::View->document(session_menu=>1));
my $clicks = 0;
my $view = PXDE::Panel::View->new(document=>$doc,on_action=>sub {},on_session=>sub {++$clicks});
$doc->show;
$ctx->update;
my ($sent,$fail) = (0,0);
my $menu = PXDE::Panel::SessionMenu->new(width=>300,height=>160,x=>10,y=>20,
    on_logout=>sub { die "Test failure\n" if $fail; ++$sent });
ok !$menu->is_visible, 'dialog starts hidden';
$doc->get_element_by_id('session')->dispatch_event('click',{button=>0});
is $clicks,1,'button requests session menu';
$menu->toggle;
ok $menu->is_visible,'confirmation visible';
is_deeply [$menu->context->dimensions], [300,160], 'caller dimensions override defaults without duplicate options';
is $sent,0,'opening does not log out';
my $old_doc = $menu->{doc};
my $old_xid = $menu->context->window->native_handle->{window};
ok $menu->reload_theme, 'replace session menu document';
is $menu->context->window->native_handle->{window}, $old_xid, 'native window unchanged';
ok $menu->is_visible, 'dialog remains visible after reload';
$menu->context->update;
ok !$old_doc->is_valid, 'old document handle invalidated';
# Test by dispatching on the dialog document owned by the menu.
$menu->{doc}->get_element_by_id('cancel')->dispatch_event('click',{button=>0});
$menu->tick;
ok !$menu->is_visible,'cancel hides';
is $sent,0,'cancel does not log out';
$menu->toggle;
$menu->{doc}->get_element_by_id('logout')->dispatch_event('click',{button=>1});
$menu->tick;
is $sent,0,'secondary click ignored';
$menu->{doc}->get_element_by_id('logout')->dispatch_event('click',{button=>0});
is $sent,0,'request deferred until outside callback';
$menu->tick;
is $sent,1,'confirmed logout sends one request';
ok !$menu->is_visible,'successful request hides dialog';
$menu->toggle;
$fail=1;
$menu->{doc}->get_element_by_id('logout')->dispatch_event('click',{button=>0});
{ local $SIG{__WARN__}=sub {}; $menu->tick }
ok $menu->is_visible,'failed request leaves dialog open';
like $menu->{doc}->get_element_by_id('status')->get_inner_rml,qr/Logout unavailable/,'failure visible';
is $sent,1,'failed request not counted';
$menu->context->_test_push_event('close');
RmlUi::pump_events(256);
$menu->tick;
ok !$menu->context,'WM close disposes dialog';
ok $ctx->is_valid,'panel survives';
$menu->close;
SKIP: {
    skip 'Session control refuses root', 4 if !$< || !$>;
    my $available = eval { require PXDE::Session::Control; require Linux::Event::Loop; 1 };
    if (!$available) {
        die $@ if $ENV{PXDE_PANEL_REQUIRE_SERVICE};
        skip 'Install PXDE::Session to test the real logout socket', 4;
    }
    my $runtime = tempdir(CLEANUP=>1);
    chmod 0700, $runtime or die $!;
    local $ENV{XDG_RUNTIME_DIR} = $runtime;
    my $loop = Linux::Event::Loop->new;
    my $requests = 0;
    my $control = PXDE::Session::Control->new(loop=>$loop, on_logout=>sub { ++$requests });
    my $real = PXDE::Panel::SessionMenu->new;
    $real->toggle;
    $real->{doc}->get_element_by_id('cancel')->dispatch_event('click',{button=>0});
    $real->tick;
    $loop->run_once(20);
    is $requests,0,'cancel sends nothing to real control socket';
    $real->toggle;
    $real->{doc}->get_element_by_id('logout')->dispatch_event('click',{button=>0});
    $real->tick;
    ok !$real->is_visible,'real socket send accepted';
    my $deadline = time + 2;
    while (!$requests && time < $deadline) { $loop->run_once(20) }
    is $requests,1,'real session endpoint receives exactly one logout request';
    ok $ctx->is_valid,'logout request does not destroy panel directly';
    $real->close;
    $control->close;
}
$ctx->window->close;
done_testing;
