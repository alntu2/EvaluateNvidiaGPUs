curl -s -X POST http://10.0.2.106:11434/api/generate     -H "Content-Type: application/json"     -d '{"model":"llama3.3:latest","prompt":"introduce Taiwan history in 1000 words","stream":false}'
