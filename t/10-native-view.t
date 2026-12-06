use v5.36;
use utf8;
use Test::More;
use PXDE::Panel::View;
BEGIN {
    eval { require RmlUi; RmlUi->VERSION('0.04'); 1 } or do {
        die $@ if $ENV{PXDE_PANEL_REQUIRE_NATIVE};
        plan skip_all => 'RmlUi 0.04 needed for native DOM tests';
    };
}
RmlUi::initialize();
my $ctx = RmlUi::create_context('panel-test', 800, 36);
my $doc = $ctx->load_document_from_string(PXDE::Panel::View->document);
my @actions;
my $view = PXDE::Panel::View->new(document => $doc,
    on_action => sub (@args) { push @actions, \@args });
my $state = { managed => 1, windows => [
    { xid => 42, title => q~Café <button id="fake"> & {{literal}}~, workspace => 0 },
], current_workspace => 0, active_window => 42, workspace_count => 2,
    workspace_names => ['Main', 'Code'] };
$view->render($state);
my $task = $doc->get_element_by_id('task-42');
ok $task, 'native task element created';
ok !$doc->get_element_by_id('fake'), 'window title cannot create native elements';
$task->dispatch_event('click', { button => 0 });
is_deeply $actions[-1], ['minimize_window', 42], 'native delegated task click';
$doc->get_element_by_id('workspace-1')->dispatch_event('click', { button => 0 });
is_deeply $actions[-1], ['switch_workspace', 1], 'native delegated workspace click';
$state->{windows}[0]{hidden} = 1;
$view->render($state);
ok !$task->is_valid, 'replaced task handle invalidated';
$doc->get_element_by_id('task-42')->dispatch_event('click', { button => 0 });
is_deeply $actions[-1], ['activate_window', 42], 'listener survives button replacement';
for (1..100) {
    $state->{windows}[0]{title} = "Title $_";
    $view->render($state);
    $doc->get_element_by_id('task-42')->dispatch_event('click', { button => 0 });
}
is scalar @actions, 103, 'repeated replacements do not accumulate listeners';
$view->render(undef, 'Desktop unavailable');
ok !$doc->get_element_by_id('task-42'), 'failure removes native controls';
$doc->close;
$ctx->update;
RmlUi::shutdown();
done_testing;
