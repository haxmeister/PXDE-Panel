package PXDE::Panel::SessionMenu;
use v5.36;
use Scalar::Util qw(weaken);
use RmlUi 0.06;
use PXDE::Panel::View;
use RmlUi::Input qw(KI_ESCAPE);

sub new ($class, %args) {
    my $logout = delete $args{on_logout} // sub {
        require PXDE::Session::Control;
        PXDE::Session::Control->logout;
    };
    my $configure = delete $args{configure};
    return bless {options=>\%args, on_logout=>$logout, configure=>$configure}, $class;
}

sub _create ($self) {
    # Merge defaults before passing options to XS, which rejects duplicate keys.
    my %window = (title=>'PXDE Session', width=>320, height=>176,
        borderless=>1, resizable=>0, %{$self->{options}}, hidden=>1);
    my $ctx = RmlUi::create_window('pxde-session-menu', %window);
    $self->{context} = $ctx;
    my $ok = eval {
        $self->{configure}->($ctx->window) if $self->{configure};
        $self->{doc} = $self->_load_theme($ctx);
        $self->{doc}->show;
        1;
    };
    unless ($ok) { my $error = $@; $self->close; die $error }
    return $ctx;
}
sub _load_theme ($self, $ctx) {
    my $path = PXDE::Panel::View->document_path('session-menu');
    my $doc = $ctx->load_document_from_string(PXDE::Panel::View->session_source($path), $path)
        or die "Cannot load session menu\n";
    my $ok = eval {
        for my $id (qw(cancel logout status)) {
            die "Session menu theme is missing #$id\n" unless $doc->get_element_by_id($id);
        }
        my $weak = $self; weaken($weak);
        for my $action (qw(cancel logout)) {
            $doc->get_element_by_id($action)->add_event_listener(click => sub ($event) {
                return unless $weak && ($event->{parameters}{button} // 0) == 0;
                $weak->{action} = $action unless $weak->{action};
            });
        }
        $doc->add_event_listener(keydown => sub ($event) {
            $weak->{action} = 'cancel' if $weak && ($event->{parameters}{key_identifier} // 0) == KI_ESCAPE;
        },1);
        1;
    };
    unless ($ok) { my $error = $@; $doc->close; die $error }
    return $doc;
}
sub reload_theme ($self) {
    my $ctx = $self->{context} or return;
    my $old = $self->{doc};
    my $candidate;
    my $ok = eval {
        $candidate = $self->_load_theme($ctx);
        $candidate->get_element_by_id('status')->set_inner_rml($old->get_element_by_id('status')->get_inner_rml);
        $candidate->show;
        $ctx->update or die "Session menu theme update failed\n";
        1;
    };
    unless ($ok) {
        my $error = $@;
        $candidate->close if $candidate;
        die $error;
    }
    $old->close;
    $self->{doc} = $candidate;
    $candidate->get_element_by_id('cancel')->focus if $self->is_visible;
    return 1;
}
sub context ($self) { $self->{context} }
sub is_visible ($self) { $self->{context} && $self->{context}->window->is_visible }
sub hide ($self) {
    delete $self->{action};
    $self->{context}->window->hide if $self->{context};
}
sub toggle ($self) {
    return $self->hide if $self->is_visible;
    my $ctx = $self->{context} // $self->_create;
    $self->{doc}->get_element_by_id('status')->set_inner_rml('');
    $ctx->window->show;
    $ctx->update;
    $self->{doc}->get_element_by_id('cancel')->focus;
    $ctx->render;
}
sub tick ($self) {
    my $ctx = $self->{context} or return;
    if ($ctx->window->close_requested) { $self->close; return }
    my $action = delete $self->{action};
    return unless $ctx->window->is_visible;
    if (defined $action && $action eq 'cancel') { $self->hide; return }
    if (defined $action && $action eq 'logout') {
        my $ok = eval { $self->{on_logout}->(); 1 };
        if ($ok) { $self->hide; return }
        warn "PXDE logout: $@";
        $self->{doc}->get_element_by_id('status')->set_inner_rml('Logout unavailable. Try again or use the session terminal.');
    }
    $ctx->update or die "Session menu update failed\n";
    $ctx->render or die "Session menu render failed\n";
}
sub close ($self) {
    delete @{$self}{qw(action doc)};
    if (my $ctx = delete $self->{context}) { $ctx->window->close if $ctx->is_valid }
}
1;
