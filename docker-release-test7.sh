#!/bin/sh
RELEASEBRANCH="patch7"
SQUASHBRANCH="squashed7"
CLIENTBRANCH="client7"
AMPACHEDIR=$PWD
COMPOSERPATH="/usr/local/bin/composer"
LOCALIP=$(ip addr show | grep -oP '(?<=inet\s)\d+(\.\d+){3}' | grep -v '127.0.0.1' | head -n 1)
DATABASE="ampachetest7"
AMPACHEPASSWORD="]@zRGb_Rs2i'XVc"

# build_release7.sh produces one set of public/squashed/client zips per version listed here, each tested
# against its own docker-compose stack. Ports follow 1<PHPTAG>80/81/82 (public/squashed/client).
PHPVERSIONS="8.2 8.3 8.4 8.5"

if [ ! -f $COMPOSERPATH ]; then
  COMPOSERPATH="$AMPACHEDIR/docker/composer"
  wget -q -O $COMPOSERPATH https://getcomposer.org/download/latest-stable/composer.phar
  chmod +x $COMPOSERPATH
fi

RELEASEVERSION=`grep -oP '[0-9]+\.[0-9]+\.[0-9]+' $AMPACHEDIR/ampache-patch7/src/Config/Init/InitializationHandlerConfig.php`
if [ ! $# -eq 0 ]; then
  RELEASEVERSION=$1
fi

APIVERSION=`grep -oP '[0-9]+\.[0-9]+\.[0-9]+' $AMPACHEDIR/ampache-patch7/src/Module/Api/Api.php`
if [ ! $# -eq 0 ]; then
  APIVERSION=$1
fi

for PHPVER in $PHPVERSIONS; do
  PHPTAG=`echo $PHPVER | tr -d '.'`
  cat /dev/null > $AMPACHEDIR/docker/log/7php${PHPTAG}.log
  cat /dev/null > $AMPACHEDIR/docker/log/7php${PHPTAG}s.log
  cat /dev/null > $AMPACHEDIR/docker/log/7php${PHPTAG}c.log
done

echo "Enter your local database user:"
read DATABASEUSER
echo "Enter your local database password:"
read DATABASEPASSWORD

# Shutdown stack

docker compose -p "release-test7" down -v

if [ ! -d $AMPACHEDIR/release-test ]; then
  mkdir $AMPACHEDIR/release-test
fi
if [ ! -d $AMPACHEDIR/release-test/7 ]; then
  mkdir $AMPACHEDIR/release-test/7
fi

# remove the old release
sudo rm -rf $AMPACHEDIR/release-test/7/php*

# Unpack the three release zips per PHP version, one per structure. Abort rather than test a stale unpack
# when a zip is missing: the containers would otherwise come up on whatever the previous run left behind,
# and pass.
for PHPVER in $PHPVERSIONS; do
  PHPTAG=`echo $PHPVER | tr -d '.'`
  for ZIP in \
    "ampache-${RELEASEVERSION}_all_php${PHPVER}.zip:php${PHPTAG}" \
    "ampache-${RELEASEVERSION}_all_php${PHPVER}_squashed.zip:php${PHPTAG}_squashed" \
    "ampache-${RELEASEVERSION}_all_php${PHPVER}_client.zip:php${PHPTAG}_client"
  do
    FILE=`echo "$ZIP" | cut -d: -f1`
    DEST=`echo "$ZIP" | cut -d: -f2`
    if [ ! -f "$AMPACHEDIR/releases/$FILE" ]; then
      echo "ERROR: missing release zip $AMPACHEDIR/releases/$FILE"
      echo "       run ./build_release7.sh $RELEASEVERSION first"
      exit 1
    fi
    unzip -oq "$AMPACHEDIR/releases/$FILE" -d "$AMPACHEDIR/release-test/7/$DEST"
  done
done

# reset perms

sudo chown -R $UID:33 $AMPACHEDIR/docker/media
sudo chmod -R 775 $AMPACHEDIR/docker/media

sudo chown -R $UID:33 $AMPACHEDIR/docker/log
sudo chmod -R 775 $AMPACHEDIR/docker/log

for PHPVER in $PHPVERSIONS; do
  PHPTAG=`echo $PHPVER | tr -d '.'`
  for DEST in php${PHPTAG} php${PHPTAG}_squashed php${PHPTAG}_client; do
    sudo chown -R $UID:33 $AMPACHEDIR/release-test/7/$DEST
    sudo chmod -R 775 $AMPACHEDIR/release-test/7/$DEST
  done
done

# ReLaunch all the containers

COMPOSEFILES=""
for PHPVER in $PHPVERSIONS; do
  PHPTAG=`echo $PHPVER | tr -d '.'`
  COMPOSEFILES="$COMPOSEFILES -f docker/test7-docker-compose${PHPTAG}.yml -f docker/test7-docker-compose${PHPTAG}_squashed.yml -f docker/test7-docker-compose${PHPTAG}_client.yml"
done

docker compose -p "release-test7" $COMPOSEFILES up -d --build

# Install DB and add the admin user
#
# Each structure gets its own database and its own ampache db user so they cannot see each other's data.
# The suffix is appended to the whole command (`${INSTALLCOMMAND}85c`) so the trailing `-d $DATABASE`
# picks it up as well as the `-u` that already carries it inline.

# public and client keep bin/ at the repo root; squashed lifts the web root, so bin/ sits under public/
CLICOMMANDROOT="php /var/www/html/bin/cli"
CLICOMMANDSQUASHED="php /var/www/html/public/bin/cli"
INSTALLERROOT="php /var/www/html/bin/installer"
INSTALLERSQUASHED="php /var/www/html/public/bin/installer"

# Any PHP warning/notice/deprecation/fatal printed by an install step is a failure, collected here and reported with the checks
PHPERRPATTERN='PHP (Warning|Notice|Deprecated|Fatal error|Parse error)|^(Warning|Notice|Deprecated|Fatal error): '
INSTALLPHPERRORS=""
install_exec() {
  INSTALLOUT=$(mktemp)
  docker exec -u root -it "$@" 2>&1 | tee "$INSTALLOUT"
  INSTALLFOUND=$(grep -E "$PHPERRPATTERN" "$INSTALLOUT" | tr -d '\r')
  if [ -n "$INSTALLFOUND" ]; then
    INSTALLPHPERRORS="${INSTALLPHPERRORS}${INSTALLLABEL}: ${INSTALLFOUND}"$'\n'
  fi
  rm -f "$INSTALLOUT"
}

install_structure() {
  dbtag=$1
  container=$2
  clicmd=$3
  installer=$4
  label=$5

  INSTALLLABEL=$label
  echo "INSTALLING $label"
  INSTALLCOMMAND="$installer install -f -U $DATABASEUSER -P $DATABASEPASSWORD -H $LOCALIP -u ${DATABASE}${dbtag} -p $DATABASE -d $DATABASE"
  install_exec $container ${INSTALLCOMMAND}${dbtag}
  install_exec $container $clicmd admin:addUser admin -p "$AMPACHEPASSWORD" -e admin@ampache.dev -l 100
  install_exec $container $clicmd admin:updateDatabase -e
  # the zip ships only the .dist files, the docker image copies them to .htaccess and the rest/play rewrites need that
  install_exec $container $installer htaccess -e
}

for PHPVER in $PHPVERSIONS; do
  PHPTAG=`echo $PHPVER | tr -d '.'`

  install_structure "$PHPTAG"   "release-test7-test7ampache${PHPTAG}-1"          "$CLICOMMANDROOT"     "$INSTALLERROOT"     "PUBLIC AMPACHE on PHP$PHPVER"
  install_structure "${PHPTAG}s" "release-test7-test7ampache${PHPTAG}_squashed-1" "$CLICOMMANDSQUASHED" "$INSTALLERSQUASHED" "SQUASHED AMPACHE on PHP$PHPVER"
  install_structure "${PHPTAG}c" "release-test7-test7ampache${PHPTAG}_client-1"   "$CLICOMMANDROOT"     "$INSTALLERROOT"     "CLIENT AMPACHE on PHP$PHPVER"
done

# Configure each install
#
# A distinct session_name and log_filename per container keeps them from sharing a session cookie on the
# same host and keeps their logs apart. The rest switches on the optional features the harness exercises.

for PHPVER in $PHPVERSIONS; do
  PHPTAG=`echo $PHPVER | tr -d '.'`

  sed -i "s/session_name = \"ampache\"/session_name = \"7php${PHPTAG}\"/g"          $AMPACHEDIR/release-test/7/php${PHPTAG}/config/ampache.cfg.php
  sed -i "s/session_name = \"ampache\"/session_name = \"7php${PHPTAG}squashed\"/g"  $AMPACHEDIR/release-test/7/php${PHPTAG}_squashed/config/ampache.cfg.php
  sed -i "s/session_name = \"ampache\"/session_name = \"7php${PHPTAG}client\"/g"    $AMPACHEDIR/release-test/7/php${PHPTAG}_client/config/ampache.cfg.php

  sed -i "s/log_filename = \"%name\.%Y%m%d\.log\"/log_filename = \"7php${PHPTAG}.log\"/g"   $AMPACHEDIR/release-test/7/php${PHPTAG}/config/ampache.cfg.php
  sed -i "s/log_filename = \"%name\.%Y%m%d\.log\"/log_filename = \"7php${PHPTAG}s.log\"/g"  $AMPACHEDIR/release-test/7/php${PHPTAG}_squashed/config/ampache.cfg.php
  sed -i "s/log_filename = \"%name\.%Y%m%d\.log\"/log_filename = \"7php${PHPTAG}c.log\"/g"  $AMPACHEDIR/release-test/7/php${PHPTAG}_client/config/ampache.cfg.php

  for CONFIG in \
    $AMPACHEDIR/release-test/7/php${PHPTAG}/config/ampache.cfg.php \
    $AMPACHEDIR/release-test/7/php${PHPTAG}_squashed/config/ampache.cfg.php \
    $AMPACHEDIR/release-test/7/php${PHPTAG}_client/config/ampache.cfg.php
  do
    # the optional features the harness exercises
    for FEATURE in allow_public_registration user_no_email_confirm captcha_public_reg licensing label show_similar api_debug_handler debug
    do
      sed -i "s/^;$FEATURE = \"true\"/$FEATURE = \"true\"/g" $CONFIG
    done
  done
done

# Point every install at a real mpd so the localplay API methods are exercised, not skipped
MPDHOST="192.168.1.21"
MPDPORT=6600

# $1 container, $2 config path (squashed keeps it under public/)
setup_localplay() {
  docker exec -u root $1 php -r '
    mysqli_report(MYSQLI_REPORT_ERROR | MYSQLI_REPORT_STRICT);
    $c = parse_ini_file($argv[3]);
    if ($c === false) {
        fwrite(STDERR, "cannot read " . $argv[3] . "\n");
        exit(1);
    }
    $m = new mysqli($c["database_hostname"], $c["database_username"], $c["database_password"], $c["database_name"]);
    $m->query("DELETE FROM `localplay_mpd`");
    $s = $m->prepare("INSERT INTO `localplay_mpd` (`name`, `owner`, `host`, `port`, `password`) VALUES (\"release-test\", 1, ?, ?, \"\")");
    $h = $argv[1]; $p = (int) $argv[2];
    $s->bind_param("si", $h, $p);
    $s->execute();
    $id = $m->insert_id;
    $m->query("UPDATE `preference` SET `value` = \"mpd\" WHERE `name` = \"localplay_controller\"");
    $m->query("UPDATE `user_preference` SET `value` = \"mpd\" WHERE `preference` = (SELECT `id` FROM `preference` WHERE `name` = \"localplay_controller\")");
    // fresh 8 installs ship without mpd_active, so MPD has no active instance to load
    $m->query("INSERT INTO `preference` (`name`, `value`, `description`, `level`, `type`, `category`, `subcategory`) SELECT \"mpd_active\", \"0\", \"MPD Active Instance\", 25, \"integer\", \"internal\", \"mpd\" FROM DUAL WHERE NOT EXISTS (SELECT 1 FROM `preference` WHERE `name` = \"mpd_active\")");
    $m->query("INSERT INTO `user_preference` (`user`, `preference`, `name`, `value`) SELECT u.`id`, p.`id`, p.`name`, \"0\" FROM `user` u JOIN `preference` p ON p.`name` = \"mpd_active\" WHERE NOT EXISTS (SELECT 1 FROM `user_preference` up WHERE up.`user` = u.`id` AND up.`preference` = p.`id`)");
    $m->query("INSERT INTO `user_preference` (`user`, `preference`, `name`, `value`) SELECT -1, p.`id`, p.`name`, \"0\" FROM `preference` p WHERE p.`name` = \"mpd_active\" AND NOT EXISTS (SELECT 1 FROM `user_preference` up WHERE up.`user` = -1 AND up.`preference` = p.`id`)");
    $m->query("UPDATE `preference` SET `value` = \"$id\" WHERE `name` = \"mpd_active\"");
    $m->query("UPDATE `user_preference` SET `value` = \"$id\" WHERE `preference` = (SELECT `id` FROM `preference` WHERE `name` = \"mpd_active\")");
  ' "$MPDHOST" "$MPDPORT" "$2" || {
    echo "ERROR: localplay setup failed on $1"
    exit 1
  }
}

for PHPVER in $PHPVERSIONS; do
  PHPTAG=`echo $PHPVER | tr -d '.'`
  setup_localplay "release-test7-test7ampache${PHPTAG}-1" /var/www/html/config/ampache.cfg.php
  setup_localplay "release-test7-test7ampache${PHPTAG}_squashed-1" /var/www/html/public/config/ampache.cfg.php
  setup_localplay "release-test7-test7ampache${PHPTAG}_client-1" /var/www/html/config/ampache.cfg.php
done

# Add the catalogs and demo data, and print the demo API key
seed_ampache() {
  python3 $AMPACHEDIR/python/release_test6.py $1 $AMPACHEPASSWORD admin
}

# Every check below prints OK, WARN (passed, but its output says something was skipped or unsure) or FAIL with its full output
# $1 is the label, the rest is the command (env VAR=value ... for its environment)
WARNPATTERN='skipped|skipping|\bskip\b|warn|no error returned|not run|unavailable'
# a zero skip count, and the API3-6 notes: those versions are frozen and never gain an error
WARNIGNORE='^$|(^|[^0-9])0 protocol\(s\) skipped|note API[3-6] .*no error returned'
CHECKLOGDIR=$(mktemp -d)
CHECKFAILURES=0
CHECKWARNINGS=0

CHECKNUMBER=0
run_check() {
  CHECKLABEL=$1
  shift
  CHECKNUMBER=$((CHECKNUMBER+1))
  CHECKOUT=$CHECKLOGDIR/$CHECKNUMBER.log
  if "$@" > "$CHECKOUT" 2>&1; then
    CHECKWARN=$(grep -iE "$WARNPATTERN" "$CHECKOUT" | grep -ivE "$WARNIGNORE")
    if [ -n "$CHECKWARN" ]; then
      echo "WARN $CHECKLABEL"
      echo "$CHECKWARN" | sed 's/^/       /'
      CHECKWARNINGS=$((CHECKWARNINGS+1))
      echo "$CHECKLABEL" >> "$CHECKLOGDIR/warned"
    else
      echo "OK   $CHECKLABEL"
    fi
  else
    echo "FAIL $CHECKLABEL"
    sed 's/^/       /' "$CHECKOUT"
    CHECKFAILURES=$((CHECKFAILURES+1))
    echo "$CHECKLABEL" >> "$CHECKLOGDIR/failed"
  fi
}

# Run the API test harness against each structure

for PHPVER in $PHPVERSIONS; do
  PHPTAG=`echo $PHPVER | tr -d '.'`
  PORTPUBLIC=1${PHPTAG}80
  PORTSQUASHED=1${PHPTAG}81
  PORTCLIENT=1${PHPTAG}82

  #release-test7-test7ampache$PHPTAG
  cat /dev/null > $AMPACHEDIR/docker/log/7php${PHPTAG}.log
  DEMOPASSWORD=$(seed_ampache http://${LOCALIP}:${PORTPUBLIC})
  run_check "php${PHPTAG} API harness" python3 $AMPACHEDIR/python/build_all7.py http://${LOCALIP}:${PORTPUBLIC} "$DEMOPASSWORD" admin 1 $APIVERSION

  #release-test7-test7ampache${PHPTAG}_squashed
  cat /dev/null > $AMPACHEDIR/docker/log/7php${PHPTAG}s.log
  DEMOPASSWORD=$(seed_ampache http://${LOCALIP}:${PORTSQUASHED})
  run_check "php${PHPTAG}_squashed API harness" python3 $AMPACHEDIR/python/build_all7.py http://${LOCALIP}:${PORTSQUASHED} "$DEMOPASSWORD" admin 1 $APIVERSION

  #release-test7-test7ampache${PHPTAG}_client
  cat /dev/null > $AMPACHEDIR/docker/log/7php${PHPTAG}c.log
  DEMOPASSWORD=$(seed_ampache http://${LOCALIP}:${PORTCLIENT})
  run_check "php${PHPTAG}_client API harness" python3 $AMPACHEDIR/python/build_all7.py http://${LOCALIP}:${PORTCLIENT} "$DEMOPASSWORD" admin 1 $APIVERSION
done

# PHP warnings printed while installing
if [ -n "$INSTALLPHPERRORS" ]; then
  echo "FAIL PHP errors during install"
  echo "$INSTALLPHPERRORS" | sed '/^$/d; s/^/       /'
  CHECKFAILURES=$((CHECKFAILURES+1))
  echo "PHP errors during install" >> "$CHECKLOGDIR/failed"
else
  echo "OK   PHP errors during install"
fi

# Errors Ampache itself logged; the containers have no outbound access, so a failed Cover Art Archive fetch is expected
IGNOREDERRORS='Cover Art Archive result'
AMPACHEERRORS=$(cat $AMPACHEDIR/docker/log/7*.log | grep Error | grep -v "$IGNOREDERRORS")
if [ -n "$AMPACHEERRORS" ]; then
  echo "FAIL Ampache log errors"
  echo "$AMPACHEERRORS" | sed 's/^/       /'
  CHECKFAILURES=$((CHECKFAILURES+1))
  echo "Ampache log errors" >> "$CHECKLOGDIR/failed"
else
  echo "OK   Ampache log errors"
fi

# Apache errors, each with the requests logged in the same container during that second (the startup notices are dropped)
# A negotiation error names the file it wanted, so its requests are narrowed to the ones for that path
apache_problems() {
  docker exec -u root $1 sh -c '
    grep -vE "AH00558|AH00163|AH00094" /var/log/apache2/error.log | while IFS= read -r line; do
      echo "$line"
      path=$(echo "$line" | sed -n "s#.*matching request: /var/www/html/public\(/[^ ]*\).*#\1#p")
      stamp=$(echo "$line" | sed -E "s#^\[[A-Za-z]+ ([A-Za-z]+) ([0-9]+) ([0-9:]+)\.[0-9]+ ([0-9]+)\].*#\2/\1/\4:\3#")
      if [ -n "$path" ]; then
        grep -F "[$stamp " /var/log/apache2/other_vhosts_access.log | grep -F "$path" | head -3 | sed "s/^/  request: /"
      else
        grep -F "[$stamp " /var/log/apache2/other_vhosts_access.log | head -3 | sed "s/^/  around: /"
      fi
    done'
}

for PHPVER in $PHPVERSIONS; do
  PHPTAG=`echo $PHPVER | tr -d '.'`
  for CONTAINER in test7ampache${PHPTAG} test7ampache${PHPTAG}_squashed test7ampache${PHPTAG}_client; do
    APACHEERRORS=$(apache_problems release-test7-${CONTAINER}-1)
    if [ -n "$APACHEERRORS" ]; then
      echo "FAIL $CONTAINER apache errors"
      echo "$APACHEERRORS" | sed 's/^/       /'
      CHECKFAILURES=$((CHECKFAILURES+1))
      echo "$CONTAINER apache errors" >> "$CHECKLOGDIR/failed"
    else
      echo "OK   $CONTAINER apache errors"
    fi
  done
done

echo
if [ $CHECKFAILURES -eq 0 ]; then
  echo "RELEASE TEST $RELEASEVERSION: every check passed, $CHECKWARNINGS with warnings"
else
  echo "RELEASE TEST $RELEASEVERSION: $CHECKFAILURES check(s) failed, $CHECKWARNINGS with warnings"
  sed 's/^/  FAIL /' "$CHECKLOGDIR/failed"
fi
[ -s "$CHECKLOGDIR/warned" ] && sed 's/^/  WARN /' "$CHECKLOGDIR/warned"
rm -rf "$CHECKLOGDIR"
[ $CHECKFAILURES -eq 0 ]
