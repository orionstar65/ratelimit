#!/bin/bash
set -e

HELM_TAG=$1

for dir in ./*/
do
    dir=${dir%*/}      # remove the trailing "/"
    yq -i --unwrapScalar ".dependencies |= map( select(.name == \"pryon-microservice\").version = \"${HELM_TAG}\")" ./${dir}/Chart_template.yaml
    yq -i --unwrapScalar ".dependencies |= map( select(.name == \"pryon-cronjob\").version = \"${HELM_TAG}\")" ./${dir}/Chart_template.yaml
done
