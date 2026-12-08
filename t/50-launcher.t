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
use File::Path qw(make_path);
use PXDE::Panel::View;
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
my $data = "$dir/data";
make_path("$data/applications", "$data/icons");
open my $app, '>', "$data/applications/fixture.desktop" or die $!;
print {$app} "[Desktop Entry]\nType=Application\nName=Fixture\nExec=/bin/true\nCategories=Utility;\n";
close $app or die $!;
my $server = PXDE::Service::Server->new(loop=>$loop,runtime_dir=>$dir,x11=>0,
    catalog_options=>{data_dirs=>[$data]},
    icon_options=>{paths=>["$data/icons"],theme=>'hicolor'});
my $ctx = RmlUi::open_window(title=>'Panel',width=>640,height=>36);
my $launcher = PXDE::Panel::Launcher->new(loop=>$loop,runtime_dir=>$dir);
my $first = $launcher->ui->window->native_handle->{window};
my $doc = $ctx->load_document_from_string(PXDE::Panel::View->document(launcher=>1));
my $toggle = 0;
my $view = PXDE::Panel::View->new(document=>$doc, on_action=>sub {}, on_launcher=>sub { ++$toggle });
$doc->show;
$ctx->update;
sub click_launcher {
    $doc->get_element_by_id('launcher')->dispatch_event('click', {button=>0});
    if ($toggle % 2) { $launcher->toggle }
    $toggle = 0;
}
ok !$launcher->ui->window->is_visible, 'launcher starts hidden';
my $deadline = time + 15;
while ($launcher->state eq 'loading' && time < $deadline) { $loop->run_once(20) }
is $launcher->state, 'ready', 'model loads asynchronously';
click_launcher();
ok $launcher->ui->window->is_visible, 'Applications button opens launcher';
ok $ctx->window->is_visible, 'panel stays visible';
click_launcher();
ok !$launcher->ui->window->is_visible, 'Applications button hides launcher';
click_launcher();
is $launcher->ui->window->native_handle->{window}, $first, 'reopen keeps native window';
is $launcher->ui->selected_id, 'fixture.desktop', 'service supplies application';
$launcher->ui->context->process_key_down(RmlUi::Input::KI_ESCAPE());
$launcher->ui->context->process_key_up(RmlUi::Input::KI_ESCAPE());
ok !$launcher->ui->window->is_visible, 'Escape hides launcher';
click_launcher();
$launcher->ui->activate;
$deadline = time + 5;
while ($launcher->ui->window->is_visible && time < $deadline) { $loop->run_once(20) }
ok !$launcher->ui->window->is_visible, 'successful service launch hides launcher';
click_launcher();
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
