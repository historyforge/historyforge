#!/bin/bash
set -e
bundle exec rails db:migrate db:seed census_detail_cache:mark_deployment

