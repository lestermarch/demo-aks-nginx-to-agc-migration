FROM node:22-alpine AS build
WORKDIR /build
# Install govuk-frontend so we can copy the precompiled CSS, JS and assets
RUN npm install govuk-frontend@6.0.0

FROM nginx:alpine
# GOV.UK Frontend expects the CSS at /stylesheets/ and assets one level up at
# /assets/ (the precompiled CSS references fonts via ../assets/fonts/).
COPY --from=build /build/node_modules/govuk-frontend/dist/govuk/govuk-frontend.min.css /usr/share/nginx/html/stylesheets/
COPY --from=build /build/node_modules/govuk-frontend/dist/govuk/govuk-frontend.min.js  /usr/share/nginx/html/javascripts/
COPY --from=build /build/node_modules/govuk-frontend/dist/govuk/assets                 /usr/share/nginx/html/assets
COPY html /usr/share/nginx/html
EXPOSE 80
