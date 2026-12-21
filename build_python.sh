#!/bin/sh

# always work from the folder this script lives in, whatever the caller's working directory
AMPACHEDIR=$(cd "$(dirname "$0")" && pwd)
cd "$AMPACHEDIR" || exit 1
BRANCH="0"
if [ ! $# -eq 0 ]; then
  BRANCH=$1
fi
COMPOSERPATH="/usr/local/bin/composer"
DEVELOPBRANCH="develop"

echo $BRANCH

if [ ! -f $COMPOSERPATH ]; then
  COMPOSERPATH="$AMPACHEDIR/docker/composer"
  wget -q -O $COMPOSERPATH https://getcomposer.org/download/latest-stable/composer.phar
  chmod +x $COMPOSERPATH
fi
sh $AMPACHEDIR/setup-python.sh

sudo chown $USER:33 -R $AMPACHEDIR/ampache-test/ampache/

cd $AMPACHEDIR/ampache-test/ampache || { echo "ERROR: $AMPACHEDIR/ampache-test/ampache not found, stopping"; exit 1; }
git fetch origin $DEVELOPBRANCH && git checkout -f $DEVELOPBRANCH && git reset --hard origin/$DEVELOPBRANCH && git pull && $COMPOSERPATH install
npm install
npm run build

# the deployed rewrite rules go stale when the .dist files change, which makes REST routes fail on the test server
cp -f public/rest/.htaccess.dist public/rest/.htaccess
cp -f public/play/.htaccess.dist public/play/.htaccess

sudo systemctl start mysql

sudo chown $USER:33 -R $AMPACHEDIR/ampache-test/ampache/config
sudo chown $USER:33 -R $AMPACHEDIR/ampache-test/docker/log
sudo mkdir -p $AMPACHEDIR/ampache-test/docker/log/ampache $AMPACHEDIR/ampache-test/docker/log/apache2
sudo chmod -R a+rwX $AMPACHEDIR/ampache-test/docker/log

docker container stop ampache-test-ampachetest-1

cd $AMPACHEDIR/ampache-test || exit 1
docker compose up -d --build

# recreate the DB
#mysql -u root -e "CREATE DATABASE ampachetest;"

echo "wake up ampache-test!"
CONTAINER="ampache-test-ampachetest-1"
if [ "$(docker inspect -f '{{.State.Running}}' $CONTAINER 2>/dev/null)" != "true" ]; then
  echo "$CONTAINER is not running, starting it"
  docker start $CONTAINER
fi
# wait up to 60 seconds for the test server to answer
READY=0
for i in $(seq 1 30); do
  if curl -s -o /dev/null -m 2 http://localhost:8989; then
    READY=1
    break
  fi
  sleep 2
done
if [ "$READY" != "1" ]; then
  echo "ERROR: $CONTAINER is not answering on http://localhost:8989, stopping"
  docker logs --tail 20 $CONTAINER
  exit 1
fi

# song_delete removes the file, so the two disposable songs the dump holds need their files back after every pass
restore_disposable_songs() {
  DISPOSABLEDIR=$AMPACHEDIR/ampache-test/docker/media/music/__ZZZ_DELETE_ME
  DISPOSABLESOURCE=$(find "$AMPACHEDIR/ampache-test/docker/media/music" -type f -name '*.mp3' -not -path "$DISPOSABLEDIR/*" | head -n 1)
  mkdir -p "$DISPOSABLEDIR"
  for SONGTITLE in ZZZ_DELETE_ME_TEST_SONG ZZZ_DELETE_ME_TEST_SONG_xml; do
    ffmpeg -nostdin -loglevel error -y -i "$DISPOSABLESOURCE" -map 0:a -c copy -map_metadata -1 \
      -metadata title="$SONGTITLE" -metadata artist="Synthetic" -metadata album="Colorsmoke EP" -metadata track=99 -metadata date=2007 \
      "$DISPOSABLEDIR/$SONGTITLE.mp3" || echo "WARN: could not make disposable song $SONGTITLE"
  done
  chmod -R a+rwX "$DISPOSABLEDIR"
}

# reset the database from the seed dump, then stop if the seed data is not all there
reset_database() {
  echo "RESET THE DATABASE"
  if ! mysql -u root ampachetest < $AMPACHEDIR/ampache-test/docker/data/sql/ampache-test.sql; then
    echo "ERROR: importing ampache-test.sql failed, stopping"
    exit 1
  fi
  docker exec ampache-test-ampachetest-1 sh -c "php /var/www/html/bin/cli admin:updateDatabase -e"
  restore_disposable_songs
  for TABLE in user catalog song album artist playlist; do
    COUNT=$(mysql -u root -N -B ampachetest -e "SELECT COUNT(*) FROM \`$TABLE\`" 2>/dev/null)
    if [ -z "$COUNT" ] || [ "$COUNT" -eq 0 ]; then
      echo "ERROR: seed data check failed, table $TABLE has no rows, stopping"
      exit 1
    fi
  done
  for SONGTITLE in ZZZ_DELETE_ME_TEST_SONG ZZZ_DELETE_ME_TEST_SONG_xml; do
    if [ ! -f "$AMPACHEDIR/ampache-test/docker/media/music/__ZZZ_DELETE_ME/$SONGTITLE.mp3" ]; then
      echo "ERROR: seed data check failed, the disposable song $SONGTITLE has no file, stopping"
      exit 1
    fi
  done
  for DIR in music podcast video; do
    if [ -z "$(find $AMPACHEDIR/ampache-test/docker/media/$DIR -type f 2>/dev/null | head -n 1)" ]; then
      echo "ERROR: seed data check failed, docker/media/$DIR has no files, stopping"
      exit 1
    fi
  done
  if [ -z "$(find $AMPACHEDIR/ampache-test/docker/art -type f 2>/dev/null | head -n 1)" ]; then
    echo "ERROR: seed data check failed, docker/art has no files, stopping"
    exit 1
  fi
  echo "seed data ok"
}

# make sure the ampache log is writable by apache and the cli
docker exec -u root ampache-test-ampachetest-1 sh -c 'mkdir -p /var/log/ampache && touch /var/log/ampache/ampache-test.log && chmod -R a+rwX /var/log/ampache'

# each version gets a fresh pair of logs, saved under its own label so the report can show them separately
RUNLOGDIR=$AMPACHEDIR/ampache-test/docker/log/runs
rm -rf "$RUNLOGDIR"
mkdir -p "$RUNLOGDIR"
LABELS=""

clear_logs() {
  docker exec -u root $CONTAINER sh -c ': > /var/log/apache2/error.log; : > /var/log/ampache/ampache-test.log'
}

# usage: run_version <label> <build_all8.py argument>
run_version() {
  LABEL=$1
  clear_logs
  reset_database
  echo "START $LABEL"
  python3 ./build_all8.py $2
  echo "DONE $LABEL"
  docker exec -u root $CONTAINER cat /var/log/apache2/error.log > "$RUNLOGDIR/$LABEL.apache.log" 2>&1
  docker exec -u root $CONTAINER cat /var/log/ampache/ampache-test.log > "$RUNLOGDIR/$LABEL.ampache.log" 2>&1
  LABELS="$LABELS $LABEL"
}

cd $AMPACHEDIR/python/ || exit 1
if [ "$BRANCH" != "0" ]; then
  run_version "$BRANCH" $BRANCH
else
  run_version API8 8
  run_version API6 6
  run_version API5 5
  run_version API4 4
  run_version API3 3
  run_version Subsonic s
  run_version OpenSubsonic o
fi

# leave the database in the seeded state
reset_database

echo
echo "===== ERROR SUMMARY ====="
printf "%-16s %8s %8s\n" "version" "apache" "ampache"
for LABEL in $LABELS; do
  printf "%-16s %8s %8s\n" "$LABEL" "$(grep -c . "$RUNLOGDIR/$LABEL.apache.log")" "$(grep -c Error "$RUNLOGDIR/$LABEL.ampache.log")"
done

for LABEL in $LABELS; do
  echo
  echo "===== $LABEL: DOCKER APACHE ERRORS LOG ====="
  cat "$RUNLOGDIR/$LABEL.apache.log"
  echo
  echo "===== $LABEL: DOCKER Ampache log errors ====="
  grep Error "$RUNLOGDIR/$LABEL.ampache.log"
done
echo
echo "full logs per version are in $RUNLOGDIR"

### Update test sql
#mysql -u root ampachetest < $AMPACHEDIR/ampache-test/docker/data/sql/ampache-test.sql
#docker exec ampache-test-ampachetest-1 sh -c "php /var/www/html/bin/cli admin:updateDatabase -e"
#mysqldump -u root ampachetest > $AMPACHEDIR/ampache-test/docker/data/sql/ampache-test.sql

# go home
cd $AMPACHEDIR

