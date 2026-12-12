#!/usr/local/bin/perl -w

# rspamd-compare-report.pl: what rspamd made of your mail beside
# SpamAssassin, summed up from the log.
#
# Part of Maia Mailguard; see LICENSE.txt for the terms.
#
# When maiad asks rspamd about each message as well ($rspamd_url in
# maiad.conf), it logs a line for each item it stores:
#
#   rspamd-compare: mail_id=61 sa=7.31 rspamd=11.20/15.00
#     action="add header" time=0.212s
#
# and when process-quarantine.pl teaches rspamd what users confirm
# ($rspamd_controller_url in maia.conf), it logs a line for each confirmed
# item:
#
#   rspamd-learn: mail_id=61 spam: learned
#
# This script reads those lines from the logs given (or from standard
# input) and prints how often the two agreed, what rspamd would have done,
# who was right about the items users confirmed, what rspamd was taught,
# how long it took to answer and how often it gave no answer. It needs no
# database and no configuration, only the log lines; give it both maiad's
# log and process-quarantine.pl's, in any order. Lines of anything else
# are passed over. A file whose name ends in .gz is read uncompressed.
#
# See docs/rspamd-compare.txt, "Reading the comparison".

use strict;
use Getopt::Long;
use IO::Uncompress::Gunzip qw($GunzipError);

sub usage() {
    print <<'USAGE';
usage: rspamd-compare-report.pl [options] [LOG...]

Reads maiad's rspamd-compare lines and process-quarantine.pl's rspamd-learn
lines from the logs given, or from standard input, and prints a summary.

  --sa-level SCORE      SpamAssassin's score from which an item counts as
                        spam (default 5)
  --rspamd-level SCORE  rspamd's score from which an item counts as spam;
                        without it, an item counts as spam for rspamd when
                        its action is add header, rewrite subject or reject
  --list N              list up to N items of each kind of disagreement,
                        newest first (default 10; 0 lists none)
  --help                this text
USAGE
}

# bail MESSAGE: says what is wrong with how the script was called, and stops.
sub bail($) {
    print STDERR "rspamd-compare-report.pl: $_[0]\n";
    exit 2;
}

sub pct($$) {
    my ($n, $of) = @_;
    $of ? sprintf('%.1f%%', 100 * $n / $of) : '-';
}

# how_often N: once, twice, or N times.
sub how_often($) {
    my ($n) = @_;
    $n == 1 ? 'once' : $n == 2 ? 'twice' : "$n times";
}

sub plural($$;$) {
    my ($n, $one, $many) = @_;
    $many = "${one}s" if !defined $many;
    "$n " . ($n == 1 ? $one : $many);
}

my $sa_level = 5;
my $rspamd_level;
my $list = 10;
my $help = 0;
GetOptions('sa-level=s'     => \$sa_level,
           'rspamd-level=s' => \$rspamd_level,
           'list=i'         => \$list,
           'help'           => \$help)
    or do { usage(); exit 2; };
if ($help) { usage(); exit 0; }
my $number = qr/^-?(?:\d+(?:\.\d*)?|\.\d+)$/;
bail("--sa-level takes a score, such as 5 or 6.5") if $sa_level !~ $number;
bail("--rspamd-level takes a score, such as 6 or 15")
    if defined $rspamd_level && $rspamd_level !~ $number;
bail("--list takes a number of 0 or more") if $list < 0;

# The actions that stand for "spam" when --rspamd-level is not given. The
# others rspamd has are no action, greylist and soft reject: a delay, not a
# verdict that the mail is spam.
my %spam_action = map { $_ => 1 } ('add header', 'rewrite subject', 'reject');

# --- reading -------------------------------------------------------------

my %item;          # mail_id => { sa, score, required, action, time, skipped }
my @unnumbered;    # items logged with mail_id=x: counted, not joined
my %symbols;       # mail_id => [ symbol names ]
my %confirmed;     # mail_id => 'spam' | 'ham'
my %learn_outcome; # learned as spam / learned as ham / learned already / not learned => count
my %not_learned;   # reason => count
my %failure;       # reason => count
my $failures = 0;
my $pauses = 0;
my $answers_again = 0;
my $not_asked = 0;
my $lines = 0;
my $compare_lines = 0;
my $learn_lines = 0;
my @sources;

sub read_line($) {
    my ($line) = @_;
    $lines++;
    return if index($line, 'rspamd-') < 0;   # most of a log is about other things
    if ($line =~ /rspamd-compare: mail_id=(\S+) sa=(\S+) rspamd=(-?[0-9.]+)\/(\S+) action="([^"]*)" time=([0-9.]+)s( skipped)?\s*$/) {
        my ($id, $sa, $score, $required, $action, $time, $skipped) = ($1, $2, $3, $4, $5, $6, $7);
        $compare_lines++;
        $action =~ tr/_/ /;
        my $entry = { id => $id, sa => ($sa =~ $number ? $sa : undef),
                      score => $score, required => $required,
                      action => $action, time => $time,
                      skipped => defined $skipped ? 1 : 0 };
        if ($id =~ /^\d+$/) {
            $item{$id} = $entry;   # the same item read twice counts once
        } else {
            push(@unnumbered, $entry);
        }
    } elsif ($line =~ /rspamd-compare: mail_id=(\S+) symbols=(.*)$/) {
        my ($ids, $list_of_symbols) = ($1, $2);
        my @names;
        push(@names, $1) while $list_of_symbols =~ /([^,()\s]+)\(-?[0-9.]+\)/g;
        for my $id (split(/,/, $ids)) {
            $symbols{$id} = [@names] if $id =~ /^\d+$/;
        }
    } elsif ($line =~ /rspamd-compare: rspamd was asked and gave no usable answer: (.*?)\s*$/) {
        my $reason = $1;
        $pauses++ if $reason =~ s/; that is \d+ in a row, it is not asked again for \d+ s$//;
        $failures++;
        $failure{$reason}++;
    } elsif ($line =~ /rspamd-compare: rspamd answers again/) {
        $answers_again++;
    } elsif ($line =~ /rspamd-compare: rspamd not asked, waiting after/) {
        $not_asked++;
    } elsif ($line =~ /rspamd-learn: mail_id=(\d+) (spam|ham): (learned already|learned|not learned)(?:: (.*?))?\s*$/) {
        my ($id, $class, $outcome, $reason) = ($1, $2, $3, $4);
        $learn_lines++;
        $confirmed{$id} = $class;
        if ($outcome eq 'learned') {
            $learn_outcome{"learned as $class"}++;
        } else {
            $learn_outcome{$outcome}++;
            $not_learned{defined $reason && $reason ne '' ? $reason : 'no reason given'}++
                if $outcome eq 'not learned';
        }
    }
}

sub read_handle($) {
    my ($fh) = @_;
    while (defined(my $line = <$fh>)) {
        read_line($line);
    }
}

if (@ARGV) {
    for my $file (@ARGV) {
        my $fh;
        if ($file =~ /\.gz$/) {
            $fh = IO::Uncompress::Gunzip->new($file)
                or bail("can't read $file: $GunzipError");
        } else {
            open($fh, '<', $file) or bail("can't read $file: $!");
        }
        read_handle($fh);
        close($fh);
        push(@sources, $file);
    }
} else {
    read_handle(\*STDIN);
    push(@sources, 'standard input');
}

if (!$compare_lines && !$learn_lines && !$failures) {
    print "No rspamd-compare or rspamd-learn lines in ",
          join(', ', @sources), " (", plural($lines, "line"), " read).\n\n",
          "maiad writes rspamd-compare lines when \$rspamd_url is set in maiad.conf\n",
          "and \$log_level is 1 or more; process-quarantine.pl writes rspamd-learn\n",
          "lines when \$rspamd_controller_url is set in maia.conf, at the info level.\n";
    exit 1;
}

# --- judging -------------------------------------------------------------

sub sa_spam($)     { my ($e) = @_; $e->{sa} >= $sa_level }
sub rspamd_spam($) {
    my ($e) = @_;
    defined $rspamd_level ? $e->{score} >= $rspamd_level : $spam_action{$e->{action}};
}

my @all = (values %item, @unnumbered);
my @skipped = grep { $_->{skipped} } @all;
my @no_sa = grep { !$_->{skipped} && !defined $_->{sa} } @all;
my @judged = grep { !$_->{skipped} && defined $_->{sa} } @all;

my %cell;   # "sa,rspamd" with 1 for spam, 0 for not spam => count
my %action;
for my $e (@judged) {
    $cell{(sa_spam($e) ? 1 : 0) . ',' . (rspamd_spam($e) ? 1 : 0)}++;
    $action{$e->{action}}++;
}
$cell{$_} ||= 0 for ('1,1', '1,0', '0,1', '0,0');
my $agreed = $cell{'1,1'} + $cell{'0,0'};

# --- printing ------------------------------------------------------------

my $rule = '=' x 26;
print "rspamd beside SpamAssassin\n$rule\n\n";
printf "Read %s from %s:\n%s and %s.\n\n",
    plural($lines, 'line'), join(', ', @sources),
    plural(scalar @all, 'rspamd-compare item'),
    plural($learn_lines, 'rspamd-learn line');

printf "SpamAssassin counts an item as spam from a score of %s (--sa-level).\n" .
       "Each recipient's own levels in Maia are not in the log; this level\n" .
       "stands in for them all.\n", $sa_level;
if (defined $rspamd_level) {
    printf "rspamd counts it as spam from a score of %s (--rspamd-level).\n", $rspamd_level;
} else {
    print "rspamd counts it as spam when its action is add header, rewrite subject\n",
          "or reject (--rspamd-level to go by its score instead).\n";
}
print "\n";

if (@all) {
    my @left_out;
    push(@left_out, sprintf('rspamd left %s unexamined', plural(scalar @skipped, 'item')))
        if @skipped;
    push(@left_out, sprintf('%s no SpamAssassin score', plural(scalar @no_sa, 'item has', 'items have')))
        if @no_sa;
    printf "Agreement, %s%s\n\n", plural(scalar @judged, 'item'),
        @left_out ? ' (' . join('; ', @left_out) . ')' : '';
    printf "  %-24s %14s %18s\n", '', 'rspamd: spam', 'rspamd: not spam';
    printf "  %-24s %14d %18d\n", 'SpamAssassin: spam',     $cell{'1,1'}, $cell{'1,0'};
    printf "  %-24s %14d %18d\n", 'SpamAssassin: not spam', $cell{'0,1'}, $cell{'0,0'};
    printf "\n  The two agree on %d of %s (%s).\n\n", $agreed, plural(scalar @judged, 'item'),
        pct($agreed, scalar @judged);
} else {
    print "No rspamd-compare lines: there is nothing to compare.\n\n";
}

if (@judged) {
    print "What rspamd would have done\n";
    my %order = ('no action' => 1, 'greylist' => 2, 'add header' => 3,
                 'rewrite subject' => 4, 'soft reject' => 5, 'reject' => 6);
    for my $act (sort { ($order{$a} || 9) <=> ($order{$b} || 9) || $a cmp $b } keys %action) {
        printf "  %-18s %8d  %7s\n", $act, $action{$act}, pct($action{$act}, scalar @judged);
    }
    print "\n";
}

# Items users confirmed, joined with what each engine said.
my %right = (spam => { n => 0, sa => 0, rspamd => 0 }, ham => { n => 0, sa => 0, rspamd => 0 });
my (@only_sa, @only_rspamd, @both_wrong);
my $confirmed_unseen = 0;
my $confirmed_unjudged = 0;
for my $id (sort { $b <=> $a } keys %confirmed) {
    my $e = $item{$id};
    if (!$e) { $confirmed_unseen++; next; }
    if ($e->{skipped} || !defined $e->{sa}) { $confirmed_unjudged++; next; }
    my $class = $confirmed{$id};
    my $want = $class eq 'spam' ? 1 : 0;
    my $sa_ok = (sa_spam($e) ? 1 : 0) == $want;
    my $rs_ok = (rspamd_spam($e) ? 1 : 0) == $want;
    $right{$class}{n}++;
    $right{$class}{sa}++ if $sa_ok;
    $right{$class}{rspamd}++ if $rs_ok;
    push(@only_sa, $id)     if $sa_ok && !$rs_ok;
    push(@only_rspamd, $id) if $rs_ok && !$sa_ok;
    push(@both_wrong, $id)  if !$sa_ok && !$rs_ok;
}

if (%confirmed) {
    print "Items users confirmed (rspamd-learn lines)\n\n";
    if ($right{spam}{n} + $right{ham}{n}) {
        printf "  %-20s %6s %20s %16s\n", '', 'items', 'SpamAssassin right', 'rspamd right';
        for my $class ('spam', 'ham') {
            my $r = $right{$class};
            printf "  %-20s %6d %12d %7s %8d %7s\n",
                $class eq 'spam' ? 'confirmed spam' : 'confirmed not spam', $r->{n},
                $r->{sa}, '(' . pct($r->{sa}, $r->{n}) . ')',
                $r->{rspamd}, '(' . pct($r->{rspamd}, $r->{n}) . ')';
        }
        print "\n";
        printf "  only SpamAssassin right  %d\n", scalar @only_sa;
        printf "  only rspamd right        %d\n", scalar @only_rspamd;
        printf "  both wrong               %d\n\n", scalar @both_wrong;
    }
    if ($confirmed_unseen) {
        printf "  %s no rspamd-compare line: stored before maiad asked\n" .
               "  rspamd, stored while rspamd gave no answer, or in a maiad log not read.\n",
            plural($confirmed_unseen, 'confirmed item has', 'confirmed items have');
    }
    if ($confirmed_unjudged) {
        printf "  %s out: rspamd left %s unexamined, or\n" .
               "  SpamAssassin's score is not known.\n",
            plural($confirmed_unjudged, 'confirmed item is left', 'confirmed items are left'),
            $confirmed_unjudged == 1 ? 'it' : 'them';
    }
    print "\n" if $confirmed_unseen || $confirmed_unjudged;

    print "What rspamd was taught\n";
    printf "  %-18s %8d\n", @$_
        for ['as spam', $learn_outcome{'learned as spam'} || 0],
            ['as not spam', $learn_outcome{'learned as ham'} || 0],
            ['learned already', $learn_outcome{'learned already'} || 0],
            ['not learned', $learn_outcome{'not learned'} || 0];
    for my $reason (sort { $not_learned{$b} <=> $not_learned{$a} || $a cmp $b } keys %not_learned) {
        printf "    %5d  %s\n", $not_learned{$reason}, $reason;
    }
    print "\n";
}

my @times = sort { $a <=> $b } map { $_->{time} } @all;
if (@times) {
    my $sum = 0;
    $sum += $_ for @times;
    my $median = $times[int($#times / 2)];
    my $p95 = $times[int(0.95 * @times + 0.999999) - 1];
    printf "rspamd's answers took %.3f s on average; half took %.3f s or less,\n" .
           "95%% took %.3f s or less, and the longest took %.3f s.\n\n",
        $sum / @times, $median, $p95, $times[-1];
}

if ($failures) {
    printf "rspamd gave no usable answer %s\n", how_often($failures);
    for my $reason (sort { $failure{$b} <=> $failure{$a} || $a cmp $b } keys %failure) {
        printf "  %5d  %s\n", $failure{$reason}, $reason;
    }
    printf "  Three failures in a row made maiad leave it alone for a while %s;\n" .
           "  it answered again %s.\n",
        how_often($pauses), how_often($answers_again)
        if $pauses || $answers_again;
    printf "  %s not asked while it was left alone (logged at \$log_level 3).\n",
        plural($not_asked, 'message was', 'messages were')
        if $not_asked;
    print "\n";
} elsif (@all) {
    print "rspamd answered every time it was asked.\n\n";
}

# Disagreements, item by item, newest first.
sub describe($) {
    my ($id) = @_;
    my $e = $item{$id};
    my $what = $confirmed{$id} ? ($confirmed{$id} eq 'spam' ? 'confirmed spam' : 'confirmed not spam') : '';
    my $line = sprintf "    mail_id %-10s SpamAssassin %7.2f   rspamd %7.2f %-16s %s",
        $id, $e->{sa}, $e->{score}, $e->{action}, $what;
    $line =~ s/\s+$//;
    "$line\n";
}

sub list_items($@) {
    my ($heading, @ids) = @_;
    return if !@ids;
    printf "  %s: %d%s\n", $heading, scalar @ids,
        @ids > $list ? ", the newest $list" : '';
    print describe($_) for (@ids > $list ? @ids[0 .. $list - 1] : @ids);
}

my @numbered = sort { $b <=> $a } grep { !$item{$_}{skipped} && defined $item{$_}{sa} } keys %item;
my @rspamd_only_spam = grep { !$confirmed{$_} && !sa_spam($item{$_}) && rspamd_spam($item{$_}) } @numbered;
my @sa_only_spam     = grep { !$confirmed{$_} && sa_spam($item{$_}) && !rspamd_spam($item{$_}) } @numbered;

if ($list && (@only_rspamd || @only_sa || @both_wrong || @rspamd_only_spam || @sa_only_spam)) {
    print "Disagreements (--list for more or fewer)\n";
    list_items('users confirmed, and only rspamd was right', @only_rspamd);
    list_items('users confirmed, and only SpamAssassin was right', @only_sa);
    list_items('users confirmed, and both were wrong', @both_wrong);
    list_items('not confirmed, spam for rspamd only', @rspamd_only_spam);
    list_items('not confirmed, spam for SpamAssassin only', @sa_only_spam);
    print "\n";
}

# The symbols rspamd gave most often where the two disagreed, from the
# lines maiad writes at $log_level 2.
sub top_symbols($@) {
    my ($heading, @ids) = @_;
    my %count;
    my $with = 0;
    for my $id (@ids) {
        next if !$symbols{$id};
        $with++;
        $count{$_}++ for @{$symbols{$id}};
    }
    return if !$with;
    my @top = (sort { $count{$b} <=> $count{$a} || $a cmp $b } keys %count)[0 .. 9];
    printf "  %s (%s):\n", $heading, plural($with, 'item');
    printf "    %-32s %5d\n", $_, $count{$_} for grep { defined } @top;
}

my @spam_for_rspamd_only = grep { !sa_spam($item{$_}) && rspamd_spam($item{$_}) } @numbered;
my @spam_for_sa_only     = grep { sa_spam($item{$_}) && !rspamd_spam($item{$_}) } @numbered;
if (grep { $symbols{$_} } @spam_for_rspamd_only, @spam_for_sa_only) {
    print "rspamd's symbols where the two disagreed, most frequent first\n";
    top_symbols('spam for rspamd only', @spam_for_rspamd_only);
    top_symbols('spam for SpamAssassin only', @spam_for_sa_only);
    print "\n";
}

exit 0;
