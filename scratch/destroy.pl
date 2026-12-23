# destroy.pl HOW: a Curses::UI screen put up and left, then Perl ended in one of several ways
use strict; use warnings;
use Curses; use Curses::UI;
my $how = shift;
my $cui = Curses::UI->new(-color_support => 0, -mouse_support => 0, -compat => 1, ($how eq 'clear' ? (-clear_on_exit => 1) : ()));
my $w = $cui->add('w', 'Window', -border => 1, -width => 30, -height => 5);
$w->add('l', 'Label', -text => 'hello', -x => 1, -y => 1);
$w->draw; doupdate();
$cui->leave_curses unless $how eq 'stay';
print STDERR "destroy.pl: about to end ($how)\n";
if ($how eq 'undef') { undef $w; undef $cui; print STDERR "destroy.pl: objects gone\n" }
exit 0;
END { print STDERR "destroy.pl: END\n" }
