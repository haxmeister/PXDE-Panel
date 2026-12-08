use v5.36;
use Test::More;
use PXDE::Panel;
use PXDE::Panel::View;
isa_ok PXDE::Panel->new, 'PXDE::Panel';
ok !eval { PXDE::Panel->new(edge => 'left'); 1 }, 'invalid edge';
ok !eval { PXDE::Panel->new(height => 0); 1 }, 'invalid height';
ok !eval { PXDE::Panel->new(typo => 1); 1 }, 'unknown option';
like PXDE::Panel::View->document, qr/id="clock"/, 'clock slot';
like PXDE::Panel::View->clock_text(0), qr/\A\d\d:\d\d\z/, 'clock format';
isa_ok PXDE::Panel->new(service=>1), 'PXDE::Panel';
ok !eval { PXDE::Panel->new(launcher=>1); 1 }, 'launcher needs service mode';
like PXDE::Panel::View->document(launcher=>1), qr/id="launcher"/, 'service mode application button';
unlike PXDE::Panel::View->document, qr/id="launcher"/, 'private worker mode unchanged';
{
    local $ENV{XDG_CURRENT_DESKTOP} = 'XFCE';
    ok !PXDE::Panel->new(service=>1)->{session_menu}, 'no automatic logout in XFCE';
    local $ENV{XDG_CURRENT_DESKTOP} = 'PXDE';
    ok PXDE::Panel->new(service=>1)->{session_menu}, 'session menu enabled in PXDE';
    ok !PXDE::Panel->new(service=>1,session_menu=>0)->{session_menu}, 'explicit disable';
}
ok !eval { PXDE::Panel->new(session_menu=>1); 1 }, 'session menu requires service mode';
like PXDE::Panel::View->document(session_menu=>1), qr/id="session"/, 'session button';
unlike PXDE::Panel::View->document, qr/id="session"/, 'no default session button in view';
done_testing;
