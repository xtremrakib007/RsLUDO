FROM node:22-alpine
WORKDIR /app
COPY package*.json ./
RUN npm install --omit=dev
COPY src ./src
COPY firebase-web-config.json ./
ENV PORT=8787
EXPOSE 8787
CMD ["npm","start"]
