package PXDE::Panel::Launcher;
use v5.36;
use PXDE::Launcher::Remote;
use PXDE::Launcher::Window;

# Own the hidden launcher window and its asynchronous model. All methods
# that touch RmlUi must run outside event callbacks on the main thread.
sub new ($class, %args) {
    my $loop = delete $args{loop};
    my $dir = delete $args{runtime_dir};
    my $configure = delete $args{configure};
    my $model = PXDE::Launcher::Remote->new(loop => $loop, runtime_dir => $dir);
    my $self = bless {model => $model, options => \%args, configure => $configure}, $class;
    my $ok = eval { $self->_create; 1 };
    if (!$ok) { my $error = $@; $self->close; die $error }
    return $self;
}
sub _create ($self) {
    my $ui = PXDE::Launcher::Window->new(launcher => $self->{model},
        defer_build => 1, hide_on_launch => 1, %{$self->{options}});
    $self->{ui} = $ui;
    $self->{configure}->($ui->window) if $self->{configure};
    $ui->watch;
    return $ui;
}
sub ui ($self) { $self->{ui} }
sub state ($self) { $self->{model}->state }
sub toggle ($self) {
    my $ui = $self->{ui} // $self->_create;
    if ($ui->window->is_visible) { $ui->hide }
    else { $ui->show; $ui->draw }
}
sub tick ($self) {
    my $ui = $self->{ui} or return;
    if ($ui->window->close_requested) {
        # RmlUi close requests are sticky. Dispose of only the window;
        # retain the loaded model so the next click can reopen it.
        $ui->close;
        delete $self->{ui};
        return;
    }
    $ui->draw if $ui->window->is_visible;
}
sub close ($self) {
    if (my $ui = delete $self->{ui}) { $ui->close }
    if (my $model = delete $self->{model}) { $model->close }
    return;
}
1;
