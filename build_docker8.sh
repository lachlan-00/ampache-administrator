#!/bin/sh

AMPACHEDIR=$PWD
BRANCH="all"
if [ ! $# -eq 0 ]; then
  BRANCH=$1
fi
START=$(date)

# Ampache 8 is PHP 8.5+ only, so php8.5 is the only zip the release publishes.
if [ $BRANCH = "master" ] || [ $BRANCH = "stable" ] || [ $BRANCH = "client" ] || [ $BRANCH = "nosql" ] || [ $BRANCH = "client-nosql" ] || [ $BRANCH = "rootless" ] || [ $BRANCH = "rootless-nosql" ] || [ $BRANCH = "all" ]; then
  RELEASEVERSION=`grep -oP '[0-9]+\.[0-9]+\.[0-9]+' ./ampache-patch8/src/Config/Init/InitializationHandlerConfig.php`
  status=$(curl --head --silent --location --output /dev/null --write-out '%{http_code}' https://github.com/ampache/ampache/releases/download/${RELEASEVERSION}/ampache-${RELEASEVERSION}_all_php8.5.zip)
  if [ "$status" != "200" ]; then
    read -p "Failed to find $RELEASEVERSION (HTTP $status)... Enter Ampache Version: " RELEASEVERSION
  fi
fi
echo $RELEASEVERSION
if [ ! -d $AMPACHEDIR/docker ]; then
  mkdir $AMPACHEDIR/docker
fi

# MASTER
if [ $BRANCH = "master" ] || [ $BRANCH = "stable" ] || [ $BRANCH = "all" ]; then
  if [ ! -d $AMPACHEDIR/docker/ampache-docker/ ]; then
    cd $AMPACHEDIR/docker && git clone -b master https://github.com/ampache/ampache-docker.git ampache-docker
  fi
  if [ ! -f $AMPACHEDIR/docker/ampache-docker/Dockerfile ]; then
    rm -rf $AMPACHEDIR/docker/ampache-docker
    cd $AMPACHEDIR/docker && git clone -b master https://github.com/ampache/ampache-docker.git ampache-docker
  fi
  cd $AMPACHEDIR/docker/ampache-docker/ && git checkout master && git reset --hard origin/master && git pull && docker buildx build --no-cache --platform linux/amd64,linux/arm64,linux/arm/v7 --build-arg VERSION=${RELEASEVERSION} -t ampache/ampache:8 -t ampache/ampache:${RELEASEVERSION} -t ampache/ampache:latest --push .
fi

# NOSQL
if [ $BRANCH = "nosql" ] || [ $BRANCH = "master" ] || [ $BRANCH = "stable" ] || [ $BRANCH = "all" ]; then
  if [ ! -d $AMPACHEDIR/docker/ampache-docker-nosql/ ]; then
    cd $AMPACHEDIR/docker && git clone -b nosql https://github.com/ampache/ampache-docker.git ampache-docker-nosql
  fi
  if [ ! -f $AMPACHEDIR/docker/ampache-docker-nosql/Dockerfile ]; then
    rm -rf $AMPACHEDIR/docker/ampache-docker-nosql
    cd $AMPACHEDIR/docker && git clone -b nosql https://github.com/ampache/ampache-docker.git ampache-docker-nosql
  fi
  cd $AMPACHEDIR/docker/ampache-docker-nosql/ && git checkout nosql && git reset --hard origin/nosql && git pull && docker buildx build --no-cache --platform linux/amd64,linux/arm64,linux/arm/v7 --build-arg VERSION=${RELEASEVERSION} -t ampache/ampache:nosql8 -t ampache/ampache:nosql${RELEASEVERSION} -t ampache/ampache:nosql --push .
fi

# CLIENT
if [ $BRANCH = "master" ] || [ $BRANCH = "stable" ] ||  [ $BRANCH = "client" ] || [ $BRANCH = "all" ]; then
  if [ ! -d $AMPACHEDIR/docker/ampache-docker-client/ ]; then
    cd $AMPACHEDIR/docker && git clone -b client https://github.com/ampache/ampache-docker.git ampache-docker-client
  fi
  if [ ! -f $AMPACHEDIR/docker/ampache-docker-client/Dockerfile ]; then
    rm -rf $AMPACHEDIR/docker/ampache-docker-client
    cd $AMPACHEDIR/docker && git clone -b client https://github.com/ampache/ampache-docker.git ampache-docker-client
  fi
  cd $AMPACHEDIR/docker/ampache-docker-client/ && git checkout client && git reset --hard origin/client && git pull && docker buildx build --no-cache --platform linux/amd64,linux/arm64,linux/arm/v7 --build-arg VERSION=${RELEASEVERSION} -t ampache/ampache:client -t ampache/ampache:client8 -t ampache/ampache:client${RELEASEVERSION} --push .
fi

# CLIENT NOSQL
if [ $BRANCH = "nosql" ] || [ $BRANCH = "master" ] || [ $BRANCH = "stable" ] ||  [ $BRANCH = "client" ] ||  [ $BRANCH = "client-nosql" ] ||  [ $BRANCH = "all" ]; then
  if [ ! -d $AMPACHEDIR/docker/ampache-docker-nosql-client/ ]; then
    cd $AMPACHEDIR/docker && git clone -b nosql-client https://github.com/ampache/ampache-docker.git ampache-docker-nosql-client
  fi
  if [ ! -f $AMPACHEDIR/docker/ampache-docker-nosql-client/Dockerfile ]; then
    rm -rf $AMPACHEDIR/docker/ampache-docker-nosql-client
    cd $AMPACHEDIR/docker && git clone -b nosql-client https://github.com/ampache/ampache-docker.git ampache-docker-nosql-client
  fi
  cd $AMPACHEDIR/docker/ampache-docker-nosql-client/ && git checkout nosql-client && git reset --hard origin/nosql-client && git pull && docker buildx build --no-cache --platform linux/amd64,linux/arm64,linux/arm/v7 --build-arg VERSION=${RELEASEVERSION} -t ampache/ampache:nosql-client -t ampache/ampache:nosql-client8 -t ampache/ampache:nosql-client${RELEASEVERSION} --push .
fi

# ROOTLESS
if [ $BRANCH = "rootless" ] || [ $BRANCH = "all" ]; then
  if [ ! -d $AMPACHEDIR/docker/ampache-docker-rootless/ ]; then
    cd $AMPACHEDIR/docker && git clone -b rootless https://github.com/ampache/ampache-docker.git ampache-docker-rootless
  fi
  if [ ! -f $AMPACHEDIR/docker/ampache-docker-rootless/Dockerfile ]; then
    rm -rf $AMPACHEDIR/docker/ampache-docker-rootless
    cd $AMPACHEDIR/docker && git clone -b rootless https://github.com/ampache/ampache-docker.git ampache-docker-rootless
  fi
  cd $AMPACHEDIR/docker/ampache-docker-rootless/ && git checkout rootless && git reset --hard origin/rootless && git pull && docker buildx build --no-cache --platform linux/amd64,linux/arm64,linux/arm/v7 --build-arg VERSION=${RELEASEVERSION} -t ampache/ampache:rootless --push .
fi

# NOSQL ROOTLESS
if [ $BRANCH = "rootless" ] || [ $BRANCH = "rootless-nosql" ] || [ $BRANCH = "all" ]; then
  if [ ! -d $AMPACHEDIR/docker/ampache-docker-nosql-rootless/ ]; then
    cd $AMPACHEDIR/docker && git clone -b nosql-rootless https://github.com/ampache/ampache-docker.git ampache-docker-nosql-rootless
  fi
  if [ ! -f $AMPACHEDIR/docker/ampache-docker-nosql-rootless/Dockerfile ]; then
    rm -rf $AMPACHEDIR/docker/ampache-docker-nosql-rootless
    cd $AMPACHEDIR/docker && git clone -b nosql-rootless https://github.com/ampache/ampache-docker.git ampache-docker-nosql-rootless
  fi
  cd $AMPACHEDIR/docker/ampache-docker-nosql-rootless/ && git checkout nosql-rootless && git reset --hard origin/nosql-rootless && git pull && docker buildx build --no-cache --platform linux/amd64,linux/arm64,linux/arm/v7 --build-arg VERSION=${RELEASEVERSION} -t ampache/ampache:nosql-rootless --push .
fi

# DEVELOP
if [ $BRANCH = "develop" ] || [ $BRANCH = "preview" ] || [ $BRANCH = "all" ]; then
  # DEFAULT
  if [ ! -d $AMPACHEDIR/docker/ampache-docker-develop/ ]; then
    cd $AMPACHEDIR/docker && git clone -b develop https://github.com/ampache/ampache-docker.git ampache-docker-develop
  fi
  if [ ! -f $AMPACHEDIR/docker/ampache-docker-develop/Dockerfile ]; then
    rm -rf $AMPACHEDIR/docker/ampache-docker-develop
    cd $AMPACHEDIR/docker && git clone -b develop https://github.com/ampache/ampache-docker.git ampache-docker-develop
  fi
  cd $AMPACHEDIR/docker/ampache-docker-develop/ && git checkout develop && git reset --hard origin/develop && git pull && docker buildx build --no-cache --platform linux/amd64,linux/arm64,linux/arm/v7 -t ampache/ampache:develop -t ampache/ampache:preview --push .
fi

if [ $BRANCH = "develop" ] || [ $BRANCH = "develop-nosql" ] || [ $BRANCH = "preview" ] || [ $BRANCH = "all" ]; then
  # NOSQL
  if [ ! -d $AMPACHEDIR/docker/ampache-docker-nosql-develop/ ]; then
    cd $AMPACHEDIR/docker && git clone -b nosql-develop https://github.com/ampache/ampache-docker.git ampache-docker-nosql-develop
  fi
  if [ ! -f $AMPACHEDIR/docker/ampache-docker-nosql-develop/Dockerfile ]; then
    rm -rf $AMPACHEDIR/docker/ampache-docker-nosql-develop
    cd $AMPACHEDIR/docker && git clone -b nosql-develop https://github.com/ampache/ampache-docker.git ampache-docker-nosql-develop
  fi
  cd $AMPACHEDIR/docker/ampache-docker-nosql-develop/ && git checkout nosql-develop && git reset --hard origin/nosql-develop && git pull && docker buildx build --no-cache --platform linux/amd64,linux/arm64,linux/arm/v7 -t ampache/ampache:nosql-develop -t ampache/ampache:nosql-preview --push .
fi

# PREVIEW
#if [ $BRANCH = "preview" ]; then
#  # DEFAULT
#  if [ ! -d $AMPACHEDIR/docker/ampache-docker-preview/ ]; then
#    cd $AMPACHEDIR/docker && git clone -b preview https://github.com/ampache/ampache-docker.git ampache-docker-preview
#  fi
#  if [ ! -f $AMPACHEDIR/docker/ampache-docker-preview/Dockerfile ]; then
#    rm -rf $AMPACHEDIR/docker/ampache-docker-preview
#    cd $AMPACHEDIR/docker && git clone -b preview https://github.com/ampache/ampache-docker.git ampache-docker-preview
#  fi
#  cd $AMPACHEDIR/docker/ampache-docker-preview/ && git checkout preview && git reset --hard origin/preview && git pull && docker buildx build --no-cache --platform linux/amd64,linux/arm64,linux/arm/v7 -t ampache/ampache:preview --push .
#
#  # NOSQL
#  if [ ! -d $AMPACHEDIR/docker/ampache-docker-nosql-preview/ ]; then
#    cd $AMPACHEDIR/docker && git clone -b nosql-preview https://github.com/ampache/ampache-docker.git ampache-docker-nosql-preview
#  fi
#  if [ ! -f $AMPACHEDIR/docker/ampache-docker-nosql-preview/Dockerfile ]; then
#    rm -rf $AMPACHEDIR/docker/ampache-docker-nosql-preview
#    cd $AMPACHEDIR/docker && git clone -b nosql-preview https://github.com/ampache/ampache-docker.git ampache-docker-nosql-preview
#  fi
#  cd $AMPACHEDIR/docker/ampache-docker-nosql-preview/ && git checkout nosql-preview && git reset --hard origin/nosql-preview && git pull && docker buildx build --no-cache --platform linux/amd64,linux/arm64,linux/arm/v7 -t ampache/ampache:nosql-preview --push .
#fi

# go home
cd $AMPACHEDIR

echo $START
date

