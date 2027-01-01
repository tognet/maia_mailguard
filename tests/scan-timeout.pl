#!/usr/bin/perl
# scan-timeout.pl: maiad's $sa_timeout stops a scan that takes too long, and
# the message keeps the score of the tests done until then.
#
#   perl tests/scan-timeout.pl [MAIAD]
#
# The lines of maiad (files/maiad, or the one named) that hand a message to
# SpamAssassin are taken out of it and run here, with this system's
# SpamAssassin and two rules of the test's own: one that matches at once, and
# one that, for a message whose subject asks for it, waits for 40 seconds, as
# a rule stuck on a server that does not answer, or on a large text, would.
# Nothing is sent anywhere. It exits with the number of failed checks.
use strict; use warnings;
use Carp; use FindBin; use File::Temp qw(tempdir);
use Mail::SpamAssassin;

my $maiad = $ARGV[0] || "$FindBin::Bin/../files/maiad";
my $failures = 0;
sub ok   { print "ok   - @_\n" }
sub fail { print "FAIL - @_\n"; $failures++ }
$| = 1;

# maiad's own lines: from its handler for the timer to the end of the check
open(my $f, '<', $maiad) or die "$maiad: $!\n";
my $code = do { local $/; <$f> };
close $f;
my ($scan) = $code =~ /\n( *\# NOTE ON TIMEOUTS:.*?\n *my\(\$rem_t\) = alarm\(0\);[^\n]*\n.*?\n) *\n *\{ local\(\$1,\$2,\$3,\$4\);  # avoid Perl 5\.8\.0\.\./s;
defined $scan or die "$maiad: the lines that scan a message are not where they were\n";

my $dir = tempdir(CLEANUP => 1);
mkdir "$dir/$_" for qw(rules site state);
open($f, '>', "$dir/MaiaSlow.pm") or die $!;
print $f <<'PM';
package MaiaSlow;
use strict; use warnings;
use Mail::SpamAssassin::Plugin;
our @ISA = qw(Mail::SpamAssassin::Plugin);
sub new { my ($class, $main) = @_; my $self = $class->SUPER::new($main); bless($self, $class); $self->register_eval_rule('maia_slow'); return $self }
sub maia_slow { my ($self, $pms) = @_; return 0 if $pms->get('Subject') !~ /slow/; my $end = time + 40; sleep 1 while time < $end; return 1 }
1;
PM
close $f;
open($f, '>', "$dir/site/test.pre") or die $!;
print $f "loadplugin Mail::SpamAssassin::Plugin::Check\nloadplugin MaiaSlow $dir/MaiaSlow.pm\n";
close $f;
open($f, '>', "$dir/rules/test.cf") or die $!;
print $f <<'CF';
use_bayes 0
util_rb_tld com
header   MAIA_FIRST   Subject =~ /scan/
score    MAIA_FIRST   3.5
priority MAIA_FIRST   -10
header   MAIA_SLOW    eval:maia_slow()
score    MAIA_SLOW    50
CF
close $f;

our ($sa_timeout, @log);
our $spamassassin_obj = Mail::SpamAssassin->new({ rules_filename => "$dir/rules", site_rules_filename => "$dir/site",
  userstate_dir => "$dir/state", dont_copy_prefs => 1, local_tests_only => 1 });
$spamassassin_obj->compile_now;
sub do_log { push(@log, $_[1]) if $_[0] <= 0 }
sub section_time { }
sub set_sa_user { }

# scan SUBJECT LIMIT: how long it took, its score, its rules
my $run_it = eval "no strict; no warnings; sub { my(\$run, \@lines) = \@_; $scan; return (\$per_msg_status->get_hits, \$per_msg_status->get_names_of_tests_hit) }"
  or die "maiad's lines do not compile here: $@";
sub scan {
  my ($subject, $limit) = @_;
  $sa_timeout = $limit;
  @log = ();
  my $start = time;
  my ($score, $rules) = eval { $run_it->({}, map { "$_\n" } "From: someone\@example.com", "Subject: $subject", '', 'hello') };
  my $err = $@;
  alarm(0);
  return (time - $start, $score, $rules, $err);
}

my ($took, $score, $rules, $err) = scan('a scan', 5);
if (!$err && $took < 5 && $score == 3.5 && !@log) { ok("a message that is scanned in time gets its score, $score ($rules), and nothing is logged") }
else { fail("a plain message: $took s, score " . ($score // 'none') . ", rules " . ($rules // '') . ", log: @log $err") }

($took, $score, $rules, $err) = scan('a slow scan', 5);
if (!$err && $took >= 4 && $took <= 10) { ok("with \$sa_timeout = 5, a scan that would take 40 seconds ends after $took") }
else { fail("with \$sa_timeout = 5, a scan that would take 40 seconds took $took $err") }
if (defined $score && $score > 3.4 && $score < 3.6 && $rules =~ /\bMAIA_FIRST\b/ && $rules !~ /MAIA_SLOW/) { ok("the message keeps the score of the tests done until then: $score ($rules)") }
else { fail("its score: " . ($score // 'none') . " (" . ($rules // '') . ")") }
if (grep { /time limit/ && /is 5;/ } @log) { ok("maiad logs it: $log[0]") }
else { fail("maiad logs no line about the time limit: " . join(' | ', map { substr($_, 0, 150) } @log)) }

# (0: no limit of maiad's, and SpamAssassin's own is 300 seconds)
($took, $score, $rules, $err) = scan('a slow scan', 0);
if (!$err && $took >= 38 && $rules =~ /MAIA_SLOW/ && !@log) { ok("with \$sa_timeout = 0 the same scan runs to its end ($took s)") }
else { fail("with \$sa_timeout = 0: $took s, rules " . ($rules // '') . ", log: @log $err") }

exit $failures;
