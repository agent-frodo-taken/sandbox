expect "go runs"                               go version
expect "go builds a program"                   sh -c 'cd "$(mktemp -d)" && printf "package main\nfunc main(){}\n" >m.go && go build -o /tmp/m m.go'
