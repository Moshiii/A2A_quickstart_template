#!/bin/bash

# Test Docker builds for all agents
echo "Testing Docker builds for all agents..."

# Test trending agent
echo "Building trending agent..."
cd trending-agent
docker build -t trending-agent .
if [ $? -eq 0 ]; then
    echo "✅ Trending agent build successful"
else
    echo "❌ Trending agent build failed"
    exit 1
fi

# Test analyzer agent
echo "Building analyzer agent..."
cd ../analyzer-agent
docker build -t analyzer-agent .
if [ $? -eq 0 ]; then
    echo "✅ Analyzer agent build successful"
else
    echo "❌ Analyzer agent build failed"
    exit 1
fi

# Test host agent
echo "Building host agent..."
cd ../host-agent
docker build -t host-agent .
if [ $? -eq 0 ]; then
    echo "✅ Host agent build successful"
else
    echo "❌ Host agent build failed"
    exit 1
fi

# Test client
echo "Building client..."
cd ../client
docker build -t client .
if [ $? -eq 0 ]; then
    echo "✅ Client build successful"
else
    echo "❌ Client build failed"
    exit 1
fi

echo "🎉 All Docker builds successful!"
