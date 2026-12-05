package PXDE::Panel;
use v5.36;
use Carp qw(croak);
use PXDE::Panel::Geometry;
use PXDE::Panel::View;

our $VERSION = '0.01';

sub new ($class, %arg) {
    my %opt = (edge => 'bottom', height => 36, reserve => 1, %arg);
    croak 'Unknown panel option' if grep { !/\A(?:edge|height|reserve)\z/ } keys %opt;
    croak 'Edge must be top or bottom' unless $opt{edge} eq 'top' || $opt{edge} eq 'bottom';
    croak 'Height must be a positive integer' unless $opt{height} =~ /\A[1-9][0-9]*\z/;
    return bless \%opt, $class;
}

sub run ($self) {
    croak 'An X11 DISPLAY is required' unless $ENV{DISPLAY};
    # SDL must create an X11 window, including in a mixed session.
    local $ENV{SDL_VIDEO_DRIVER} = 'x11';
    require RmlUi;
    croak 'Install the RmlUi native-window-control development branch first'
        unless RmlUi::Context->can('window');
    require Linux::Event::Loop;
    require Linux::Event::Kernel::Timer;
    require PXDE::Panel::X11;
    my $desktop = PXDE::Panel::X11->new;
    my $g = $desktop->geometry(edge => $self->{edge}, height => $self->{height});
    my $ctx = RmlUi::open_window(title => 'PXDE Panel',
        width => $g->{width}, height => $g->{height},
        x => $g->{x}, y => $g->{y},
        resizable => 0, borderless => 1, hidden => 1);
    my ($loop, $frame, $clock);
    my $ok = eval {
        my $window = $ctx->window or die "No native RmlUi window\n";
        my $native = $window->native_handle;
        die "RmlUi did not provide an X11 window ID\n"
            unless $native->{platform} eq 'x11' && $native->{window};
        $desktop->configure_dock($native->{window}, $g, $self->{reserve});
        my $doc = $ctx->load_document_from_string(PXDE::Panel::View->document)
            or die "Cannot load panel document\n";
        my $label = $doc->get_element_by_id('clock') or die "Missing clock element\n";
        my $last;
        my $update_clock = sub {
            my $text = PXDE::Panel::View->clock_text;
            if (!defined($last) || $last ne $text) {
                $label->set_inner_rml($text);
                $last = $text;
            }
        };
        $update_clock->();
        $doc->show;
        $ctx->update or die "RmlUi update failed\n";
        $window->show;
        $ctx->render or die "RmlUi render failed\n";

        $loop = Linux::Event::Loop->new;
        my $quit = 0;
        local $SIG{INT} = local $SIG{TERM} = sub { $quit = 1 };
        # SDL's bundled backend has no pollable event fd at present.
        # Keep this temporary UI pump separate from widget timers.
        $frame = Linux::Event::Kernel::Timer->new(loop => $loop, every => 0.05,
            on_timer => sub ($timer) {
                if ($quit || !$ctx->process_events(0)) {
                    $loop->stop;
                    return;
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
    $frame->cancel if $frame;
    $clock->cancel if $clock;
    RmlUi::shutdown();
    die $error unless $ok;
    return;
}
1;
