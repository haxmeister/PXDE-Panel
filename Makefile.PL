use v5.36;
use ExtUtils::MakeMaker;
die "PXDE::Panel requires Linux\n" unless $^O eq 'linux';
WriteMakefile(
    NAME => 'PXDE::Panel',
    VERSION_FROM => 'lib/PXDE/Panel.pm',
    ABSTRACT => 'X11 desktop panel for PXDE',
    AUTHOR => 'Joshua S. Day',
    LICENSE => 'mit',
    MIN_PERL_VERSION => '5.036',
    EXE_FILES => ['bin/pxde-panel'],
    PREREQ_PM => {
        'Linux::Event' => '0.122',
        'RmlUi' => '0.06',
        'PXDE::XCB' => '0.001',
        'PXDE::X11' => '0.005',
    },
    PM => {
        'lib/PXDE/Panel.pm' => '$(INST_LIB)/PXDE/Panel.pm',
        'lib/PXDE/Panel/Geometry.pm' => '$(INST_LIB)/PXDE/Panel/Geometry.pm',
        'lib/PXDE/Panel/Launcher.pm' => '$(INST_LIB)/PXDE/Panel/Launcher.pm',
        'lib/PXDE/Panel/Remote.pm' => '$(INST_LIB)/PXDE/Panel/Remote.pm',
        'lib/PXDE/Panel/SessionMenu.pm' => '$(INST_LIB)/PXDE/Panel/SessionMenu.pm',
        'lib/PXDE/Panel/View.pm' => '$(INST_LIB)/PXDE/Panel/View.pm',
        'lib/PXDE/Panel/X11.pm' => '$(INST_LIB)/PXDE/Panel/X11.pm',
        'lib/PXDE/Panel/assets/panel.rml' => '$(INST_LIB)/PXDE/Panel/assets/panel.rml',
        'lib/PXDE/Panel/assets/panel.rcss' => '$(INST_LIB)/PXDE/Panel/assets/panel.rcss',
        'lib/PXDE/Panel/assets/session-menu.rml' => '$(INST_LIB)/PXDE/Panel/assets/session-menu.rml',
        'lib/PXDE/Panel/assets/session-menu.rcss' => '$(INST_LIB)/PXDE/Panel/assets/session-menu.rcss',
    },
    TEST_REQUIRES => { 'Test::More' => 0 },
    META_MERGE => { 'meta-spec' => {version => 2},
        prereqs => {runtime => {suggests => {'PXDE::Service' => '0.002', 'PXDE::Launcher' => '0.001', 'PXDE::Session' => '0.001'}}}, resources => { repository => {
        type => 'git',
        url => 'https://github.com/haxmeister/PXDE-Panel.git',
        web => 'https://github.com/haxmeister/PXDE-Panel',
    }, bugtracker => { web => 'https://github.com/haxmeister/PXDE-Panel/issues' } } },
);
