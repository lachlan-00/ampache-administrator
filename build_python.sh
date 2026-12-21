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

# Clean up the log files
docker exec -u root ampache-test-ampachetest-1 sh -c '[ -f /var/log/apache2/error.log ] && : > /var/log/apache2/error.log'
docker exec -u root ampache-test-ampachetest-1 sh -c '[ -f /var/log/ampache/ampache-test.log ] && : > /var/log/ampache/ampache-test.log'

cd $AMPACHEDIR/python/ || exit 1
if [ "$BRANCH" != "0" ]; then
  reset_database
  echo "START $BRANCH"
  python3 ./build_all8.py $BRANCH
  echo "DONE $BRANCH"
else
  reset_database
  echo "START 8"
  python3 ./build_all8.py 8
  echo "DONE 8"
  reset_database
  echo "START 6"
  python3 ./build_all8.py 6
  echo "DONE 6"

  reset_database
  echo "START 5"
  python3 ./build_all8.py 5
  echo "DONE 5"

  reset_database
  echo "START 4"
  python3 ./build_all8.py 4
  echo "DONE 4"

  reset_database
  echo "START 3"
  python3 ./build_all8.py 3
  echo "DONE 3"

  reset_database
  echo "START Subsonic"
  python3 ./build_all8.py s
  echo "DONE Subsonic"

  reset_database
  echo "START OpenSubsonic"
  python3 ./build_all8.py o
  echo "DONE OpenSubsonic"
fi

reset_database

echo
echo "DOCKER APACHE ERRORS LOG"
docker exec -u root -it ampache-test-ampachetest-1 cat /var/log/apache2/error.log

echo
echo "DOCKER Ampache log errors"
docker exec -u root -it ampache-test-ampachetest-1 cat /var/log/ampache/ampache-test.log | grep Error

### Update test sql
#mysql -u root ampachetest < $AMPACHEDIR/ampache-test/docker/data/sql/ampache-test.sql
#docker exec ampache-test-ampachetest-1 sh -c "php /var/www/html/bin/cli admin:updateDatabase -e"
#mysqldump -u root ampachetest > $AMPACHEDIR/ampache-test/docker/data/sql/ampache-test.sql

cat $AMPACHEDIR/ampache-test/docker/log/apache2/error.log
# go home
cd $AMPACHEDIR

