package PXDE::Panel::View;
use v5.36;
use POSIX qw(strftime);
use File::Basename qw(dirname);
use File::Spec;
use Encode qw(decode FB_CROAK);
use Scalar::Util qw(weaken);
use MIME::Base64 qw(decode_base64 encode_base64);

sub new ($class, %arg) {
    my $self = bless { doc => $arg{document}, on_action => $arg{on_action},
        markup => {}, state => undef, images => $arg{images} // {},
        register_image => $arg{register_image}, remove_image => $arg{remove_image} }, $class;
    my $weak = $self;
    weaken($weak);
    # Delegate to permanent containers so replacing buttons never adds listeners.
    for my $slot (qw(tasks workspaces)) {
        $self->{doc}->get_element_by_id($slot)->add_event_listener(click => sub ($event) {
            return unless $weak;
            my $button = $event->{parameters}{button};
            return if defined($button) && $button != 0;
            my $element = $event->{target};
            while ($element) {
                my $id = $element->id;
                last if $id eq $slot;
                if ($id =~ /\A(?:task|workspace)-[0-9]+\z/) {
                    my @action = $weak->action($id);
                    $weak->{on_action}->(@action) if @action;
                    last;
                }
                $element = $element->parent_element;
            }
        });
    }
    if (my $cb = $arg{on_session}) {
        $self->{doc}->get_element_by_id('session')->add_event_listener(click => sub ($event) {
            $cb->() unless ($event->{parameters}{button} // 0) != 0;
        });
    }
    if (my $cb = $arg{on_launcher}) {
        $self->{doc}->get_element_by_id('launcher')->add_event_listener(click => sub ($event) {
            $cb->() unless ($event->{parameters}{button} // 0) != 0;
        });
    }
    return $self;
}

sub _escape ($text) {
    $text =~ s/&/&amp;/g;
    $text =~ s/</&lt;/g;
    $text =~ s/>/&gt;/g;
    $text =~ s/"/&quot;/g;
    $text =~ s/'/&#39;/g;
    # RmlUi data bindings use braces. Desktop titles must remain literal text.
    $text =~ s/\{/&#123;/g;
    $text =~ s/\}/&#125;/g;
    return $text;
}

sub tasks ($class, $state) {
    return () unless $state && $state->{managed};
    return grep {
        !$_->{skip_taskbar} &&
        (!defined($_->{workspace}) || !defined($state->{current_workspace}) ||
         $_->{workspace} == 0xffffffff || $_->{workspace} == $state->{current_workspace})
    } $state->{windows}->@*;
}

# The worker sends small, straight-alpha RGBA images. Treat IPC data as
# data, not markup. A fixed pool of source names bounds RmlUi metadata.
sub _icon_data ($icon) {
    return unless ref($icon) eq 'HASH';
    my ($w, $h, $b64) = @$icon{qw(width height rgba_base64)};
    return if grep { !defined($_) || ref($_) } ($w, $h, $b64);
    return unless $w =~ /\A(?:[1-9]|1[0-9]|2[0-4])\z/ &&
        $h =~ /\A(?:[1-9]|1[0-9]|2[0-4])\z/;
    my $len = 4 * $w * $h;
    return unless length($b64) == 4 * int(($len + 2) / 3);
    my $bytes = decode_base64($b64);
    return unless length($bytes) == $len && encode_base64($bytes, '') eq $b64;
    return ($w, $h, $bytes);
}

sub _sync_icons ($self, $state) {
    my (%needed, %window_keys, @order, %next, %used);
    return ({}, []) unless $self->{register_image} && $self->{remove_image};
    if ($state && $state->{managed}) {
        for my $window ($state->{windows}->@*) {
            next if $window->{skip_taskbar};
            my ($w, $h, $bytes) = _icon_data($window->{icon});
            next unless defined $bytes;
            my $key = pack('CC', $w, $h) . $bytes;
            unless (exists $needed{$key}) {
                next if @order >= 512;
                push @order, $key;
                $needed{$key} = [$w, $h, $bytes];
            }
            $window_keys{$window->{xid}} = $key;
        }
    }
    my $old = $self->{images};
    # Preserve shared images even on another workspace or after title changes.
    for my $key (@order) {
        next unless exists $old->{$key};
        $next{$key} = $old->{$key};
        $used{$old->{$key}{slot}} = 1;
    }
    my @free = grep { !$used{$_} } 0 .. 511;
    for my $key (@order) {
        next if exists $next{$key};
        last unless @free;
        my $slot = shift @free;
        my ($w, $h, $bytes) = $needed{$key}->@*;
        next unless $self->{register_image}->("panel-icon-$slot", $w, $h, $bytes);
        $next{$key} = { slot => $slot, width => $w, height => $h };
        $used{$slot} = 1;
    }
    my @retired = map { "panel-icon-$_->{slot}" }
        grep { !$used{$_->{slot}} } values %$old;
    $self->{images} = \%next;
    my %windows = map { $_ => $next{$window_keys{$_}} } keys %window_keys;
    return (\%windows, \@retired);
}

sub _icon_markup ($image) {
    return '<span class="task-fallback"></span>' unless $image;
    my ($w, $h) = @$image{qw(width height)};
    my $edge = $w > $h ? $w : $h;
    if ($edge > 16) {
        $w = int($w * 16 / $edge) || 1;
        $h = int($h * 16 / $edge) || 1;
    }
    return '<img class="task-icon" src="?rmlui-image:panel-icon-' . $image->{slot} .
        '" style="width:' . $w . 'px;height:' . $h . 'px;"/>';
}

sub render ($self, $state, $status = 'Connecting to desktop...') {
    $self->{state} = $state;
    my ($tasks, $workspaces) = ('', '');
    my ($icons, $retired) = $self->_sync_icons($state);
    if ($state && $state->{managed}) {
        for my $w ($self->tasks($state)) {
            my $class = 'task';
            $class .= ' active' if ($state->{active_window} // 0) == $w->{xid};
            $class .= ' hidden' if $w->{hidden};
            my $title = length($w->{title} // '') ? $w->{title} : 'Untitled';
            # Bound visible labels; the full title remains available as a tooltip.
            my $label = length($title) > 48 ? substr($title, 0, 47) . "\x{2026}" : $title;
            $tasks .= '<button id="task-' . $w->{xid} . '" class="' . $class .
                '" title="' . _escape($title) . '">' . _icon_markup($icons->{$w->{xid}}) .
                _escape($label) . '</button>';
        }
        for my $index (0 .. ($state->{workspace_count} // 0) - 1) {
            my $name = $state->{workspace_names}[$index];
            $name = '' unless defined $name;
            my $label = length($name) ? $name : '' . ($index + 1);
            $label = substr($label, 0, 15) . "\x{2026}" if length($label) > 16;
            my $class = 'workspace';
            $class .= ' active' if defined($state->{current_workspace}) &&
                $index == $state->{current_workspace};
            $workspaces .= '<button id="workspace-' . $index . '" class="' . $class .
                '" title="' . _escape(length($name) ? $name : 'Workspace ' . ($index + 1)) .
                '">' . _escape($label) . '</button>';
        }
    } else {
        $tasks = '<span class="status">' . _escape($state ? 'No EWMH desktop available' : $status) . '</span>';
    }
    for my $pair ([tasks => $tasks], [workspaces => $workspaces]) {
        my ($id, $rml) = @$pair;
        next if defined($self->{markup}{$id}) && $self->{markup}{$id} eq $rml;
        $self->{doc}->get_element_by_id($id)->set_inner_rml($rml);
        $self->{markup}{$id} = $rml;
    }
    # Remove only after the old DOM references have been replaced.
    $self->{remove_image}->($_) for @$retired;
}

sub action ($self, $id) {
    my $state = $self->{state};
    return unless $state && $state->{managed};
    if ($id =~ /\Atask-([0-9]+)\z/) {
        my $xid = 0 + $1;
        my ($w) = grep { $_->{xid} == $xid } $self->tasks($state);
        return unless $w;
        return (($state->{active_window} // 0) == $xid && !$w->{hidden}
            ? 'minimize_window' : 'activate_window', $xid);
    }
    if ($id =~ /\Aworkspace-([0-9]+)\z/) {
        my $index = 0 + $1;
        return if $index >= ($state->{workspace_count} // 0);
        return if defined($state->{current_workspace}) && $index == $state->{current_workspace};
        return ('switch_workspace', $index);
    }
    return;
}

sub document_path ($class, $component = 'panel') {
    die "Unknown panel theme component\n" unless $component eq 'panel' || $component eq 'session-menu';
    my $dir = File::Spec->catdir(dirname(__FILE__), 'assets');
    if (defined(my $root = $ENV{PXDE_THEME_DIR})) {
        die "PXDE_THEME_DIR must be an absolute directory\n"
            unless File::Spec->file_name_is_absolute($root) && -d $root;
        my $override = File::Spec->catdir($root, $component);
        $dir = $override if -e $override || -l $override;
    }
    for my $ext (qw(rml rcss)) {
        my $path = File::Spec->catfile($dir, "$component.$ext");
        die "Missing $component theme file: $path\n" unless -f $path && -r _;
    }
    return File::Spec->rel2abs(File::Spec->catfile($dir, "$component.rml"));
}

sub _read_theme ($path) {
    die "Missing theme file: $path\n" unless -f $path;
    open my $fh, '<:raw', $path or die "Cannot open $path: $!\n";
    my $bytes = '';
    while (1) {
        my $n = read($fh, my $part, 65536);
        die "Cannot read $path: $!\n" unless defined $n;
        last unless $n;
        $bytes .= $part;
        die "Theme file exceeds 1 MiB: $path\n" if length($bytes) > 1048576;
    }
    close $fh or die "Cannot close $path: $!\n";
    return decode('UTF-8', $bytes, FB_CROAK);
}

sub _svg ($dir, $name) {
    die "SVG include must be a local .svg filename\n" unless $name =~ /\A[A-Za-z0-9_-][A-Za-z0-9_.-]*\.svg\z/;
    my $svg = _read_theme(File::Spec->catfile($dir, $name));
    $svg =~ s/\A\s*<\?xml[^?]*\?>\s*//;
    die "Invalid SVG include: $name\n" unless $svg =~ /\A\s*<svg\b[\s\S]*<\/svg>\s*\z/;
    return $svg;
}
sub session_source ($class, $path) {
    my $dir = dirname($path);
    my $rml = _read_theme($path);
    my $css = _read_theme(File::Spec->catfile($dir, 'session-menu.rcss'));
    die "RCSS must not contain a closing style tag\n" if $css =~ m{</style}i;
    my $n = $rml =~ s{<link type="text/rcss" href="session-menu\.rcss"\s*/>}{<style type="text/rcss">$css</style>}g;
    die "session-menu.rml needs one session-menu.rcss stylesheet link\n" unless $n == 1;
    $rml =~ s{<!-- PXDE_SVG ([^<>]+) -->}{_svg($dir, $1)}ge;
    return $rml;
}
sub document ($class, %opt) {
    my $path = $opt{path} // $class->document_path;
    my $rml = _read_theme($path);
    my $css = _read_theme(File::Spec->catfile(dirname($path), 'panel.rcss'));
    die "RCSS must not contain a closing style tag\n" if $css =~ m{</style}i;
    for my $marker (qw(PXDE_STYLE PXDE_LAUNCHER PXDE_SESSION)) {
        my $count = () = $rml =~ /<!-- \Q$marker\E -->/g;
        die "panel.rml must contain exactly one $marker marker\n" unless $count == 1;
    }
    $rml =~ s/<!-- PXDE_STYLE -->/<style type="text\/rcss">$css<\/style>/;
    my $brand = $opt{launcher} ? '<button id="launcher">Applications</button>' : '<span id="brand">PXDE</span>';
    my $session = $opt{session_menu} ? '<button id="session">Session</button>' : '';
    $rml =~ s/<!-- PXDE_LAUNCHER -->/$brand/;
    $rml =~ s/<!-- PXDE_SESSION -->/$session/;
    $rml =~ s{<!-- PXDE_SVG ([^<>]+) -->}{_svg(dirname($path), $1)}ge;
    return $rml;
}

sub clock_text ($class, $epoch = time) {
    return strftime('%H:%M', localtime($epoch));
}
1;
