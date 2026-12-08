package PXDE::Panel::SessionMenu;
use v5.36;
use Scalar::Util qw(weaken);
use RmlUi 0.06;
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
        my $doc = $ctx->load_document_from_string(<<'RML') or die "Cannot load session menu\n";
<rml><head><style>
body { background-color: #20242b; color: #e8eaf0; font-size: 14px; margin: 0; padding: 14px; }
h2 { font-size: 18px; margin-bottom: 10px; }
p { margin-bottom: 10px; }
button { display: inline-block; padding: 6px 12px; margin-right: 8px; background-color: #343b46; color: #e8eaf0; border-width: 1px; border-color: #66758a; }
button:hover { background-color: #414b5b; }
#status { color: #edb5a3; font-size: 12px; margin-top: 8px; }
</style></head><body>
<h2>Log out of PXDE?</h2>
<p>Save your work before ending this session.</p>
<button id="cancel">Cancel</button><button id="logout">Log out</button>
<div id="status"></div>
</body></rml>
RML
        $self->{doc} = $doc;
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
        $doc->show;
        1;
    };
    unless ($ok) { my $error = $@; $self->close; die $error }
    return $ctx;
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
