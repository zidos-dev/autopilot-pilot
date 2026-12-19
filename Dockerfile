FROM docker.io/library/busybox:latest
COPY www /www
EXPOSE 8080
CMD ["httpd","-f","-p","8080","-h","/www"]
