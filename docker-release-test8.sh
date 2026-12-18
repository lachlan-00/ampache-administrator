#!/bin/sh
RELEASEBRANCH="patch8"
SQUASHBRANCH="squashed8"
CLIENTBRANCH="client8"
AMPACHEDIR=$PWD
COMPOSERPATH="/usr/local/bin/composer"
LOCALIP=$(ip addr show | grep -oP '(?<=inet\s)\d+(\.\d+){3}' | grep -v '127.0.0.1' | head -n 1)
DATABASE="ampachetest8"
AMPACHEPASSWORD="]@zRGb_Rs2i'XVc"

# Ampache 8 requires PHP 8.5+ (composer.json "php": ">=8.5"). build_release8.sh produces one set of
# public/squashed/client zips per version listed here, each tested against its own docker-compose stack.
# Ports follow 1<PHPTAG>80/81/82 (public/squashed/client), matching the test7 script's convention.
PHPVERSIONS="8.5 8.6"

if [ ! -f $COMPOSERPATH ]; then
  COMPOSERPATH="$AMPACHEDIR/docker/composer"
  wget -q -O $COMPOSERPATH https://getcomposer.org/download/latest-stable/composer.phar
  chmod +x $COMPOSERPATH
fi

RELEASEVERSION=`grep -oP '[0-9]+\.[0-9]+\.[0-9]+' $AMPACHEDIR/ampache-patch8/src/Config/Init/InitializationHandlerConfig.php`
if [ ! $# -eq 0 ]; then
  RELEASEVERSION=$1
fi

APIVERSION=`grep -oP '[0-9]+\.[0-9]+\.[0-9]+' $AMPACHEDIR/ampache-patch8/src/Module/Api/Api.php`
if [ ! $# -eq 0 ]; then
  APIVERSION=$1
fi

for PHPVER in $PHPVERSIONS; do
  PHPTAG=`echo $PHPVER | tr -d '.'`
  cat /dev/null > $AMPACHEDIR/docker/log/8php${PHPTAG}.log
  cat /dev/null > $AMPACHEDIR/docker/log/8php${PHPTAG}s.log
  cat /dev/null > $AMPACHEDIR/docker/log/8php${PHPTAG}c.log
done

echo "Enter your local database user:"
read DATABASEUSER
echo "Enter your local database password:"
read DATABASEPASSWORD

# Shutdown stack

docker-compose -p "release-test8" down -v

if [ ! -d $AMPACHEDIR/release-test ]; then
  mkdir $AMPACHEDIR/release-test
fi
if [ ! -d $AMPACHEDIR/release-test/8 ]; then
  mkdir $AMPACHEDIR/release-test/8
fi

# remove the old release
sudo rm -rf $AMPACHEDIR/release-test/8/php*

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
      echo "       run ./build_release8.sh $RELEASEVERSION first"
      exit 1
    fi
    unzip -oq "$AMPACHEDIR/releases/$FILE" -d "$AMPACHEDIR/release-test/8/$DEST"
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
    sudo chown -R $UID:33 $AMPACHEDIR/release-test/8/$DEST
    sudo chmod -R 775 $AMPACHEDIR/release-test/8/$DEST
  done
done

# ReLaunch all the containers

COMPOSEFILES=""
for PHPVER in $PHPVERSIONS; do
  PHPTAG=`echo $PHPVER | tr -d '.'`
  COMPOSEFILES="$COMPOSEFILES -f docker/test8-docker-compose${PHPTAG}.yml -f docker/test8-docker-compose${PHPTAG}_squashed.yml -f docker/test8-docker-compose${PHPTAG}_client.yml"
done

docker-compose -p "release-test8" $COMPOSEFILES up -d --build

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

install_structure() {
  dbtag=$1
  container=$2
  clicmd=$3
  installer=$4
  label=$5

  echo "INSTALLING $label"
  INSTALLCOMMAND="$installer install -f -U $DATABASEUSER -P $DATABASEPASSWORD -H $LOCALIP -u ${DATABASE}${dbtag} -p $DATABASE -d $DATABASE"
  docker exec -u root -it $container ${INSTALLCOMMAND}${dbtag}
  docker exec -u root -it $container $clicmd admin:addUser admin -p "$AMPACHEPASSWORD" -e admin@ampache.dev -l 100
  # one account per access level, so verify_live_errors.py can reach the level checks (guest, user, content manager, manager)
  docker exec -u root -it $container $clicmd admin:addUser verify_guest -p "$AMPACHEPASSWORD" -e verify_guest@ampache.dev -l 5
  docker exec -u root -it $container $clicmd admin:addUser verify_user -p "$AMPACHEPASSWORD" -e verify_user@ampache.dev -l 25
  docker exec -u root -it $container $clicmd admin:addUser verify_cm -p "$AMPACHEPASSWORD" -e verify_cm@ampache.dev -l 50
  docker exec -u root -it $container $clicmd admin:addUser verify_manager -p "$AMPACHEPASSWORD" -e verify_manager@ampache.dev -l 75
  docker exec -u root -it $container $clicmd admin:updateDatabase -e
  # the zip ships only the .dist files, the rest/play rewrites and -MultiViews need the real ones as the docker image makes them
  docker exec -u root -it $container $installer htaccess -e -p
}

for PHPVER in $PHPVERSIONS; do
  PHPTAG=`echo $PHPVER | tr -d '.'`

  install_structure "$PHPTAG"   "release-test8-test8ampache${PHPTAG}-1"          "$CLICOMMANDROOT"     "$INSTALLERROOT"     "PUBLIC AMPACHE on PHP$PHPVER"
  install_structure "${PHPTAG}s" "release-test8-test8ampache${PHPTAG}_squashed-1" "$CLICOMMANDSQUASHED" "$INSTALLERSQUASHED" "SQUASHED AMPACHE on PHP$PHPVER"
  install_structure "${PHPTAG}c" "release-test8-test8ampache${PHPTAG}_client-1"   "$CLICOMMANDROOT"     "$INSTALLERROOT"     "CLIENT AMPACHE on PHP$PHPVER"
done

# Configure each install
#
# A distinct session_name and log_filename per container keeps them from sharing a session cookie on the
# same host and keeps their logs apart. The rest switches on the optional features the harness exercises.
# `api_debug_handler` is deliberately absent from the list: Ampache8 removed the config option entirely.

for PHPVER in $PHPVERSIONS; do
  PHPTAG=`echo $PHPVER | tr -d '.'`

  sed -i "s/session_name = \"ampache\"/session_name = \"8php${PHPTAG}\"/g"          $AMPACHEDIR/release-test/8/php${PHPTAG}/config/ampache.cfg.php
  sed -i "s/session_name = \"ampache\"/session_name = \"8php${PHPTAG}squashed\"/g"  $AMPACHEDIR/release-test/8/php${PHPTAG}_squashed/config/ampache.cfg.php
  sed -i "s/session_name = \"ampache\"/session_name = \"8php${PHPTAG}client\"/g"    $AMPACHEDIR/release-test/8/php${PHPTAG}_client/config/ampache.cfg.php

  sed -i "s/log_filename = \"%name\.%Y%m%d\.log\"/log_filename = \"8php${PHPTAG}.log\"/g"   $AMPACHEDIR/release-test/8/php${PHPTAG}/config/ampache.cfg.php
  sed -i "s/log_filename = \"%name\.%Y%m%d\.log\"/log_filename = \"8php${PHPTAG}s.log\"/g"  $AMPACHEDIR/release-test/8/php${PHPTAG}_squashed/config/ampache.cfg.php
  sed -i "s/log_filename = \"%name\.%Y%m%d\.log\"/log_filename = \"8php${PHPTAG}c.log\"/g"  $AMPACHEDIR/release-test/8/php${PHPTAG}_client/config/ampache.cfg.php

  for CONFIG in \
    $AMPACHEDIR/release-test/8/php${PHPTAG}/config/ampache.cfg.php \
    $AMPACHEDIR/release-test/8/php${PHPTAG}_squashed/config/ampache.cfg.php \
    $AMPACHEDIR/release-test/8/php${PHPTAG}_client/config/ampache.cfg.php
  do
    # every optional feature the API gates on, so the harness reaches each one instead of an access-denied
    for FEATURE in allow_public_registration user_no_email_confirm captcha_public_reg licensing label show_similar \
                   wanted catalog_filter catalog_disable broadcast use_rss allow_lost_password enable_custom_metadata waveform debug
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
    // switch on the protocol backends verify_live_protocols.py probes
    $m->query("UPDATE `user_preference` SET `value` = \"1\" WHERE `preference` IN (SELECT `id` FROM `preference` WHERE `name` IN (\"daap_backend\", \"upnp_backend\", \"webdav_backend\", \"jellyfin_backend_enable\"))");
  ' "$MPDHOST" "$MPDPORT" "$2" || {
    echo "ERROR: localplay setup failed on $1"
    exit 1
  }
}

for PHPVER in $PHPVERSIONS; do
  PHPTAG=`echo $PHPVER | tr -d '.'`
  setup_localplay "release-test8-test8ampache${PHPTAG}-1" /var/www/html/config/ampache.cfg.php
  setup_localplay "release-test8-test8ampache${PHPTAG}_squashed-1" /var/www/html/public/config/ampache.cfg.php
  setup_localplay "release-test8-test8ampache${PHPTAG}_client-1" /var/www/html/config/ampache.cfg.php
done

# Add the catalogs and demo data, and print the demo API key
# A catalog added by the API that no user can see is a release bug; it is reported at the end, and a database update
# (which adds every catalog to the default filter group) lets the rest of the run carry on
CATALOGFILTERLOG=$(mktemp)

# song_delete removes the file it deletes, and every container shares docker/media, so each structure gets its own copies
# build_all8.py finds them by title: ZZZ_DELETE_ME_TEST_SONG for the json pass and ZZZ_DELETE_ME_TEST_SONG_xml for the xml pass
VERIFYDIR=$AMPACHEDIR/ampache-develop/resources/scripts/api-docs
DISPOSABLEDIR=$AMPACHEDIR/docker/media/music/ZZZ_DELETE_ME
add_disposable_songs() {
  rm -rf "$DISPOSABLEDIR"
  mkdir -p "$DISPOSABLEDIR"
  DISPOSABLESOURCE=$(find "$AMPACHEDIR/docker/media/music" -type f -name '*.mp3' -not -path "$DISPOSABLEDIR/*" | head -n 1)
  for SONGTITLE in ZZZ_DELETE_ME_TEST_SONG ZZZ_DELETE_ME_TEST_SONG_xml; do
    ffmpeg -nostdin -loglevel error -y -i "$DISPOSABLESOURCE" -map 0:a -c copy -map_metadata -1 \
      -metadata title="$SONGTITLE" -metadata artist="ZZZ_DELETE_ME" -metadata album="ZZZ_DELETE_ME" \
      "$DISPOSABLEDIR/$SONGTITLE.mp3" >&2 || echo "could not make disposable song $SONGTITLE" >&2
  done
  chmod -R 775 "$DISPOSABLEDIR"
}

# smartlist_delete looks for ZZZ_DELETE_ME_TEST_SMARTLIST_json and _xml, a fresh install has neither
add_disposable_smartlists() {
  AMPACHE_HOST="$1" AMPACHE_APIKEY="$2" AMPACHE_USER=admin python3 -c "
import sys
sys.path.insert(0, '$VERIFYDIR')
from pathlib import Path
from verify_openapi_shapes import Client, load_env
client = Client(load_env(Path('/nonexistent')))
client.handshake()
client.version = 800000
for fmt in ('json', 'xml'):
    client.get('json', {'action': 'smartlist_create', 'auth': client.auth, 'version': 800000, 'name': 'ZZZ_DELETE_ME_TEST_SMARTLIST_' + fmt, 'type': 'public', 'rule_1': 'title', 'rule_1_operator': 0, 'rule_1_input': 'a'})
" >&2 || echo "could not seed the disposable smartlists on $1" >&2
}

seed_ampache() {
  SEEDURL=$1
  SEEDCONTAINER=$2
  SEEDCLI=$3
  SEEDLABEL=$4
  add_disposable_songs
  SEEDOUT=$(python3 $AMPACHEDIR/python/release_test6.py $SEEDURL $AMPACHEPASSWORD admin)
  if [ $? -eq 3 ]; then
    echo "CATALOG FILTER FAIL $SEEDLABEL: a catalog added through the API is not visible" >&2
    echo "$SEEDLABEL" >> $CATALOGFILTERLOG
    docker exec -u root $SEEDCONTAINER $SEEDCLI admin:updateDatabase -e >&2
    SEEDOUT=$(python3 $AMPACHEDIR/python/release_test6.py $SEEDURL $AMPACHEPASSWORD admin)
  fi
  add_disposable_smartlists "$SEEDURL" "$(python3 $AMPACHEDIR/python/release_test6.py $SEEDURL $AMPACHEPASSWORD admin)"
  echo "$SEEDOUT"
}

# Run the API test harness against each structure

for PHPVER in $PHPVERSIONS; do
  PHPTAG=`echo $PHPVER | tr -d '.'`
  PORTPUBLIC=1${PHPTAG}80
  PORTSQUASHED=1${PHPTAG}81
  PORTCLIENT=1${PHPTAG}82

  echo
  #release-test8-test8ampache$PHPTAG
  cat /dev/null > $AMPACHEDIR/docker/log/8php${PHPTAG}.log
  DEMOPASSWORD=$(seed_ampache http://${LOCALIP}:${PORTPUBLIC} release-test8-test8ampache${PHPTAG}-1 "$CLICOMMANDROOT" php${PHPTAG})
  echo "Testing $RELEASEVERSION php${PHPTAG} - $DEMOPASSWORD -"
  echo "python3 $AMPACHEDIR/python/build_all8.py http://${LOCALIP}:${PORTPUBLIC} $DEMOPASSWORD"
  python3 $AMPACHEDIR/python/build_all8.py http://${LOCALIP}:${PORTPUBLIC} $DEMOPASSWORD admin 1 $APIVERSION 8

  echo
  #release-test8-test8ampache${PHPTAG}_squashed
  cat /dev/null > $AMPACHEDIR/docker/log/8php${PHPTAG}s.log
  DEMOPASSWORD=$(seed_ampache http://${LOCALIP}:${PORTSQUASHED} release-test8-test8ampache${PHPTAG}_squashed-1 "$CLICOMMANDSQUASHED" php${PHPTAG}_squashed)
  echo "Testing $RELEASEVERSION php${PHPTAG}_squashed $DEMOPASSWORD"
  echo "python3 $AMPACHEDIR/python/build_all8.py http://${LOCALIP}:${PORTSQUASHED} $DEMOPASSWORD"
  python3 $AMPACHEDIR/python/build_all8.py http://${LOCALIP}:${PORTSQUASHED} $DEMOPASSWORD admin 1 $APIVERSION 8

  echo
  #release-test8-test8ampache${PHPTAG}_client
  cat /dev/null > $AMPACHEDIR/docker/log/8php${PHPTAG}c.log
  DEMOPASSWORD=$(seed_ampache http://${LOCALIP}:${PORTCLIENT} release-test8-test8ampache${PHPTAG}_client-1 "$CLICOMMANDROOT" php${PHPTAG}_client)
  echo "Testing $RELEASEVERSION php${PHPTAG}_client $DEMOPASSWORD"
  echo "python3 $AMPACHEDIR/python/build_all8.py http://${LOCALIP}:${PORTCLIENT} $DEMOPASSWORD"
  python3 $AMPACHEDIR/python/build_all8.py http://${LOCALIP}:${PORTCLIENT} $DEMOPASSWORD admin 1 $APIVERSION 8
done

rm -rf "$DISPOSABLEDIR"

# Run the Playwright UI smoke test against each structure
#
# The python harness above only exercises the API, so it never notices a broken template, a 404'd asset
# or a JS error on the actual rendered page -- the kind of regression that has hit squashed/client on UI
# changes. This drives a real headless browser through login, then crawls every page reachable from the
# real #header/#sidebar links (including clicking the AJAX-only home/preferences/admin tabs to reveal
# their content), using each structure's own real admin password (not the API auth key $DEMOPASSWORD
# above).
#
# client's user-facing pages (including play/) live under /client; its admin/rest/server/etc. infra stays
# at the web root, which the crawl follows correctly since it filters by origin rather than by path prefix.

if [ ! -d $AMPACHEDIR/playwright/node_modules ]; then
  (cd $AMPACHEDIR/playwright && npm install)
fi

PLAYWRIGHTFAILS=0

for PHPVER in $PHPVERSIONS; do
  PHPTAG=`echo $PHPVER | tr -d '.'`
  PORTPUBLIC=1${PHPTAG}80
  PORTSQUASHED=1${PHPTAG}81
  PORTCLIENT=1${PHPTAG}82

  echo
  echo "Testing $RELEASEVERSION php${PHPTAG} UI"
  node $AMPACHEDIR/playwright/release-smoke.js "http://${LOCALIP}:${PORTPUBLIC}" php${PHPTAG} admin "$AMPACHEPASSWORD" || PLAYWRIGHTFAILS=$((PLAYWRIGHTFAILS+1))

  echo
  echo "Testing $RELEASEVERSION php${PHPTAG}_squashed UI"
  node $AMPACHEDIR/playwright/release-smoke.js "http://${LOCALIP}:${PORTSQUASHED}" php${PHPTAG}_squashed admin "$AMPACHEPASSWORD" || PLAYWRIGHTFAILS=$((PLAYWRIGHTFAILS+1))

  echo
  echo "Testing $RELEASEVERSION php${PHPTAG}_client UI"
  node $AMPACHEDIR/playwright/release-smoke.js "http://${LOCALIP}:${PORTCLIENT}/client" php${PHPTAG}_client admin "$AMPACHEPASSWORD" || PLAYWRIGHTFAILS=$((PLAYWRIGHTFAILS+1))
done

echo
echo "PLAYWRIGHT UI SMOKE TEST: $PLAYWRIGHTFAILS structure(s) failed"

# Subsonic/OpenSubsonic probe against each structure
#
# Neither the harness nor the crawl plays media, so a layout whose stream proxy points at the wrong path
# (client's play/ lives under /client) passes both. verify_live_subsonic.py fetches stream, download,
# getCoverArt and getAvatar and fails on a non-200/206 status or an empty body.

SUBSONICFAILS=0
PROBEDIR=$AMPACHEDIR/api-verify

# A fresh install has no smartlist, so the probes below would skip smartlist, smartlist_songs and their REST routes
# smartlist_create refuses a name that already exists, so seeding twice is harmless

for PHPVER in $PHPVERSIONS; do
  PHPTAG=`echo $PHPVER | tr -d '.'`
  for LAYOUT in "1${PHPTAG}80 php${PHPTAG}" "1${PHPTAG}81 php${PHPTAG}_squashed" "1${PHPTAG}82 php${PHPTAG}_client"; do
    set -- $LAYOUT
    SEEDKEY=$(python3 $AMPACHEDIR/python/release_test6.py http://${LOCALIP}:$1 $AMPACHEPASSWORD admin)
    AMPACHE_HOST="http://${LOCALIP}:$1" AMPACHE_APIKEY="$SEEDKEY" AMPACHE_USER=admin python3 -c "
import sys
sys.path.insert(0, '$VERIFYDIR')
from pathlib import Path
from verify_openapi_shapes import Client, load_env
client = Client(load_env(Path('/nonexistent')))
client.handshake()
client.version = 800000
print('$2 smartlist seed:', client.get('json', {'action': 'smartlist_create', 'auth': client.auth, 'version': 800000, 'name': 'release-test smartlist', 'type': 'public', 'rule_1': 'title', 'rule_1_operator': 0, 'rule_1_input': 'a'})[:80].replace(chr(10), ' '))
" || echo "could not seed a smartlist on $2"
  done
done

for PHPVER in $PHPVERSIONS; do
  PHPTAG=`echo $PHPVER | tr -d '.'`
  for LAYOUT in "1${PHPTAG}80 php${PHPTAG}" "1${PHPTAG}81 php${PHPTAG}_squashed" "1${PHPTAG}82 php${PHPTAG}_client"; do
    set -- $LAYOUT
    echo
    echo "Testing $RELEASEVERSION $2 Subsonic"
    SUBSONICKEY=$(python3 $AMPACHEDIR/python/release_test6.py http://${LOCALIP}:$1 $AMPACHEPASSWORD admin)
    AMPACHE_HOST="http://${LOCALIP}:$1" AMPACHE_APIKEY="$SUBSONICKEY" AMPACHE_USER=admin \
      python3 $PROBEDIR/verify_live_subsonic.py --env /nonexistent --strict || SUBSONICFAILS=$((SUBSONICFAILS+1))
  done
done

echo
echo "SUBSONIC PROBE: $SUBSONICFAILS structure(s) failed"

echo
if [ -s $CATALOGFILTERLOG ]; then
  echo "CATALOG FILTER CHECK: a new catalog was not visible on:"
  cat $CATALOGFILTERLOG
else
  echo "CATALOG FILTER CHECK: every new catalog was visible"
fi

# Jellyfin, DAAP, UPnP and WebDAV probe against each structure (skipped per protocol while its backend is off)

PROTOCOLFAILS=0

for PHPVER in $PHPVERSIONS; do
  PHPTAG=`echo $PHPVER | tr -d '.'`
  for LAYOUT in "1${PHPTAG}80 php${PHPTAG}" "1${PHPTAG}81 php${PHPTAG}_squashed" "1${PHPTAG}82 php${PHPTAG}_client"; do
    set -- $LAYOUT
    echo
    echo "Testing $RELEASEVERSION $2 protocols"
    AMPACHE_HOST="http://${LOCALIP}:$1" AMPACHE_USER=admin AMPACHE_PASSWORD="$AMPACHEPASSWORD" \
      python3 $PROBEDIR/verify_live_protocols.py --env /nonexistent --strict --require || PROTOCOLFAILS=$((PROTOCOLFAILS+1))
  done
done

echo
echo "PROTOCOL PROBE: $PROTOCOLFAILS structure(s) failed"

# Declared errors, access levels and config-file feature gates: the probe switches each gate off in the container's config,
# expects access denied, and restores the file. The four verify_* accounts reach the level checks.

GATEFAILS=0

for PHPVER in $PHPVERSIONS; do
  PHPTAG=`echo $PHPVER | tr -d '.'`
  for LAYOUT in "1${PHPTAG}80 php${PHPTAG} /var/www/html/config/ampache.cfg.php" \
                "1${PHPTAG}81 php${PHPTAG}_squashed /var/www/html/public/config/ampache.cfg.php" \
                "1${PHPTAG}82 php${PHPTAG}_client /var/www/html/config/ampache.cfg.php"
  do
    set -- $LAYOUT
    echo
    echo "Testing $RELEASEVERSION $2 errors, levels and config gates"
    GATEKEY=$(python3 $AMPACHEDIR/python/release_test6.py http://${LOCALIP}:$1 $AMPACHEPASSWORD admin)
    AMPACHE_HOST="http://${LOCALIP}:$1" AMPACHE_APIKEY="$GATEKEY" AMPACHE_USER=admin \
    AMPACHE_LEVEL_GUEST_NAME=verify_guest AMPACHE_LEVEL_GUEST_PASSWORD="$AMPACHEPASSWORD" \
    AMPACHE_LEVEL_USER_NAME=verify_user AMPACHE_LEVEL_USER_PASSWORD="$AMPACHEPASSWORD" \
    AMPACHE_LEVEL_CONTENT_MANAGER_NAME=verify_cm AMPACHE_LEVEL_CONTENT_MANAGER_PASSWORD="$AMPACHEPASSWORD" \
    AMPACHE_LEVEL_MANAGER_NAME=verify_manager AMPACHE_LEVEL_MANAGER_PASSWORD="$AMPACHEPASSWORD" \
      python3 $PROBEDIR/verify_live_errors.py --env /nonexistent --strict --config-gates --yes \
        --config-file "$3" --config-container "release-test8-test8ampache$(echo $2 | sed 's/^php//')-1" || GATEFAILS=$((GATEFAILS+1))
  done
done

echo
echo "ERROR PROBE: $GATEFAILS structure(s) failed"

# XML against JSON: every read action must carry the same data in both formats

XMLFAILS=0

for PHPVER in $PHPVERSIONS; do
  PHPTAG=`echo $PHPVER | tr -d '.'`
  for LAYOUT in "1${PHPTAG}80 php${PHPTAG}" "1${PHPTAG}81 php${PHPTAG}_squashed" "1${PHPTAG}82 php${PHPTAG}_client"; do
    set -- $LAYOUT
    echo
    echo "Testing $RELEASEVERSION $2 XML against JSON"
    XMLKEY=$(python3 $AMPACHEDIR/python/release_test6.py http://${LOCALIP}:$1 $AMPACHEPASSWORD admin)
    AMPACHE_HOST="http://${LOCALIP}:$1" AMPACHE_APIKEY="$XMLKEY" AMPACHE_USER=admin \
      python3 $PROBEDIR/verify_live_xml.py --env /nonexistent --strict || XMLFAILS=$((XMLFAILS+1))
  done
done

echo
echo "XML PROBE: $XMLFAILS structure(s) failed"

echo "PRINT ERRORS"
cat $AMPACHEDIR/docker/log/8*.log | grep Error

echo
echo "DOCKER APACHE ERRORS LOG"
for PHPVER in $PHPVERSIONS; do
  PHPTAG=`echo $PHPVER | tr -d '.'`

  echo
  echo "test8ampache${PHPTAG}"
  docker exec -u root -it release-test8-test8ampache${PHPTAG}-1 cat /var/log/apache2/error.log
  echo
  echo "test8ampache${PHPTAG}_squashed"
  docker exec -u root -it release-test8-test8ampache${PHPTAG}_squashed-1 cat /var/log/apache2/error.log
  echo
  echo "test8ampache${PHPTAG}_client"
  docker exec -u root -it release-test8-test8ampache${PHPTAG}_client-1 cat /var/log/apache2/error.log
done
