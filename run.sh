
#!/bin/bash

# Start the agent servers in the background
cd trending-agent && python trending_agent.py &
trending_pid=$!

cd ../analyzer-agent && python analyzer_agent.py &
analyzer_pid=$!

cd ../host-agent && python host_agent.py &
host_pid=$!

# Wait for the servers to start
sleep 5

# Run the client tests
cd ../client && python client.py

# Kill the agent servers
kill $trending_pid
kill $analyzer_pid
kill $host_pid
