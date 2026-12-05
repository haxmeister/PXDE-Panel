package PXDE::Panel::View;
use v5.36;
use POSIX qw(strftime);

sub document ($class) {
    return <<'RML';
<rml>
<head>
<style>
body { margin: 0; padding: 0; background-color: #20242b;
       color: #e8eaf0; font-size: 14px; width: 100%; height: 100%; }
#bar { display: flex; width: 100%; height: 100%; align-items: center; }
#brand { padding-left: 12px; font-weight: bold; color: #e8eaf0; }
#center { flex: 1; }
#clock { padding-right: 12px; }
</style>
</head>
<body>
<div id="bar"><span id="brand">PXDE</span><div id="center"></div><span id="clock"></span></div>
</body>
</rml>
RML
}

sub clock_text ($class, $epoch = time) {
    return strftime('%H:%M', localtime($epoch));
}
1;
