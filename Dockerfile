FROM nginx:stable-alpine

COPY site/ /usr/share/nginx/html/
COPY screenshots/home.jpg /usr/share/nginx/html/screenshots/home.jpg

HEALTHCHECK --interval=30s --timeout=3s --start-period=5s --retries=3 \
  CMD wget --no-verbose --tries=1 --spider http://127.0.0.1/ || exit 1

EXPOSE 80

CMD ["nginx", "-g", "daemon off;"]
