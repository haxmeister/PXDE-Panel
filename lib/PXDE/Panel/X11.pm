package PXDE::Panel::X11;
use v5.36;
use X11::Protocol;
use PXDE::Panel::Geometry;

sub new ($class) {
    my $x = X11::Protocol->new;
    return bless { x => $x, root => $x->root }, $class;
}

sub geometry ($self, %arg) {
    my %root = $self->{x}->GetGeometry($self->{root});
    return PXDE::Panel::Geometry->calculate(
        width => $root{width}, screen_height => $root{height}, %arg);
}

sub _property ($self, $win, $name) {
    my $x = $self->{x};
    return $x->GetProperty($win, $x->atom($name), 'AnyPropertyType', 0, 4096, 0);
}

# Compatibility bridge until RmlUi exposes SDL's X11 window ID.
# Match the exact process-specific title; never modify a similarly named window.
sub find_window ($self, $title, $pid) {
    my $x = $self->{x};
    my ($clients, undef, $format) = $self->_property($self->{root}, '_NET_CLIENT_LIST');
    my @queue = map { [$_, 0] } ($format == 32 ? unpack('L*', $clients) : ());
    my (undef, undef, @children) = $x->QueryTree($self->{root});
    push @queue, map { [$_, 0] } @children;
    my %seen;
    while (my $entry = shift @queue) {
        my ($id, $depth) = @$entry;
        next if $seen{$id}++;
        # Other clients can disappear between QueryTree and GetProperty.
        my $matched = eval {
            my ($name) = $self->_property($id, '_NET_WM_NAME');
            ($name) = $self->_property($id, 'WM_NAME') unless length $name;
            if ($name eq $title) {
                my ($raw, undef, $fmt) = $self->_property($id, '_NET_WM_PID');
                $fmt != 32 || length($raw) != 4 || unpack('L', $raw) == $pid;
            } else { 0 }
        };
        return $id if $matched;
        next if $depth >= 3;
        my @tree = eval { $x->QueryTree($id) };
        splice @tree, 0, 2;
        push @queue, map { [$_, $depth + 1] } @tree;
    }
    return;
}

sub _set32 ($self, $win, $name, $type, @values) {
    my $x = $self->{x};
    $x->ChangeProperty($win, $x->atom($name), $x->atom($type),
        32, 'Replace', pack('L*', @values));
}

sub _message ($self, $win, $name, @data) {
    my $x = $self->{x};
    push @data, 0 while @data < 5;
    my $event = $x->pack_event(name => 'ClientMessage', window => $win,
        type => $x->atom($name), format => 32, data => pack('L5', @data));
    $x->SendEvent($self->{root}, 0,
        $x->pack_event_mask(qw(SubstructureNotify SubstructureRedirect)), $event);
}

sub configure_dock ($self, $win, $g, $reserve) {
    my $x = $self->{x};
    $self->_set32($win, '_NET_WM_WINDOW_TYPE', 'ATOM',
        $x->atom('_NET_WM_WINDOW_TYPE_DOCK'));
    # Motif decoration hint: decorations explicitly set to zero.
    $self->_set32($win, '_MOTIF_WM_HINTS', '_MOTIF_WM_HINTS', 2, 0, 0, 0, 0);
    for my $state (qw(SKIP_TASKBAR SKIP_PAGER STICKY ABOVE)) {
        $self->_message($win, '_NET_WM_STATE', 1,
            $x->atom("_NET_WM_STATE_$state"), 0, 1);
    }
    $self->_message($win, '_NET_WM_DESKTOP', 0xffffffff, 1);
    my ($supported, undef, $fmt) = $self->_property($self->{root}, '_NET_SUPPORTED');
    my %supported = map { $_ => 1 } ($fmt == 32 ? unpack('L*', $supported) : ());
    if ($supported{$x->atom('_NET_MOVERESIZE_WINDOW')}) {
        # StaticGravity, x/y/width/height valid, normal application source.
        $self->_message($win, '_NET_MOVERESIZE_WINDOW', 10 | (15 << 8) | (1 << 12),
            @$g{qw(x y width height)});
    } else {
        $x->ConfigureWindow($win, map { $_ => $g->{$_} } qw(x y width height));
    }
    if ($reserve) {
        $self->_set32($win, '_NET_WM_STRUT_PARTIAL', 'CARDINAL', @{$g->{strut}});
        $self->_set32($win, '_NET_WM_STRUT', 'CARDINAL', @{$g->{strut}}[0..3]);
    } else {
        $x->DeleteProperty($win, $x->atom($_)) for qw(_NET_WM_STRUT_PARTIAL _NET_WM_STRUT);
    }
    # Round trip also reports protocol errors before returning.
    $x->GetGeometry($win);
    return;
}
1;
