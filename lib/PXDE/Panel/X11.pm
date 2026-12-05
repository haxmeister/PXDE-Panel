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

sub _set32 ($self, $win, $name, $type, @values) {
    my $x = $self->{x};
    $x->ChangeProperty($win, $x->atom($name), $x->atom($type),
        32, 'Replace', pack('L*', @values));
}

sub configure_dock ($self, $win, $g, $reserve) {
    my $x = $self->{x};
    my %geometry = $x->GetGeometry($win);
    die "Panel window belongs to a different X11 screen\n"
        unless $geometry{root} == $self->{root};
    $self->_set32($win, '_NET_WM_WINDOW_TYPE', 'ATOM',
        $x->atom('_NET_WM_WINDOW_TYPE_DOCK'));
    # Motif decoration hint: decorations explicitly set to zero.
    $self->_set32($win, '_MOTIF_WM_HINTS', '_MOTIF_WM_HINTS', 2, 0, 0, 0, 0);
    # Before the initial map, EWMH state and desktop are properties,
    # not client messages (which are used for already managed windows).
    $self->_set32($win, '_NET_WM_STATE', 'ATOM',
        map { $x->atom("_NET_WM_STATE_$_") } qw(SKIP_TASKBAR SKIP_PAGER STICKY ABOVE));
    $self->_set32($win, '_NET_WM_DESKTOP', 'CARDINAL', 0xffffffff);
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
