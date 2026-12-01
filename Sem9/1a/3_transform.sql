\set ON_ERROR_STOP on
\encoding utf8

CREATE SCHEMA IF NOT EXISTS gold;

CREATE TABLE IF NOT EXISTS gold.dim_user (
    user_id INT PRIMARY KEY,
    gender CHAR(1) NOT NULL CHECK (gender IN ('M', 'F')),
    zip_code VARCHAR(10),
    age_group VARCHAR(20) NOT NULL,
    occupation VARCHAR(50) NOT NULL
);

CREATE TABLE IF NOT EXISTS gold.dim_movie (
    movie_id INT PRIMARY KEY,
    title VARCHAR(200) NOT NULL,
    release_year INT,
    genre_name VARCHAR(200) NOT NULL
);

CREATE TABLE IF NOT EXISTS gold.dim_date (
    date_id INT PRIMARY KEY,
    rated_at DATE NOT NULL UNIQUE,
    day INT NOT NULL,
    month INT NOT NULL,
    year INT NOT NULL,
    day_of_week INT NOT NULL,
    day_name VARCHAR(10) NOT NULL,
    week INT NOT NULL,
    month_name VARCHAR(10) NOT NULL,
    quarter INT NOT NULL
);

CREATE TABLE IF NOT EXISTS gold.dim_time (
    time_id INT PRIMARY KEY,
    rated_time TIME NOT NULL UNIQUE,
    second INT NOT NULL,
    minute INT NOT NULL,
    hour INT NOT NULL,
    time_of_day VARCHAR(10) NOT NULL
);

CREATE TABLE IF NOT EXISTS gold.fact_rating (
    rating_id INT PRIMARY KEY,
    rating DECIMAL(2,1) NOT NULL,
    rating_count INT NOT NULL DEFAULT 1,
    rating_percentage INT NOT NULL,
    user_id INT NOT NULL REFERENCES gold.dim_user(user_id),
    time_id INT NOT NULL REFERENCES gold.dim_time(time_id),
    date_id INT NOT NULL REFERENCES gold.dim_date(date_id),
    movie_id INT NOT NULL REFERENCES gold.dim_movie(movie_id)
);

CREATE INDEX IF NOT EXISTS idx_fact_rating_user_id ON gold.fact_rating(user_id);
CREATE INDEX IF NOT EXISTS idx_fact_rating_movie_id ON gold.fact_rating(movie_id);
CREATE INDEX IF NOT EXISTS idx_fact_rating_date_id ON gold.fact_rating(date_id);
CREATE INDEX IF NOT EXISTS idx_fact_rating_time_id ON gold.fact_rating(time_id);

BEGIN;

TRUNCATE TABLE gold.fact_rating, gold.dim_user, gold.dim_movie, gold.dim_date, gold.dim_time;

INSERT INTO gold.dim_user (user_id, gender, zip_code, age_group, occupation)
SELECT 
    u.user_id,
    u.gender,
    u.zip_code,
    COALESCE(a.age_group_name, 'unknown'),
    COALESCE(o.occupation_name, 'unknown')
FROM silver.stg_users u
LEFT JOIN silver.stg_age_group a ON a.age_group_id = u.age
LEFT JOIN silver.stg_occupations o ON o.occupation_id = u.occupation_id
ORDER BY u.user_id;

INSERT INTO gold.dim_movie (movie_id, title, release_year, genre_name)
SELECT 
    m.movie_id,
    m.title,
    m.release_year,
    COALESCE(STRING_AGG(g.genre_name, ', ' ORDER BY g.genre_name), 'unknown') AS genre_name
FROM silver.stg_movies m
LEFT JOIN silver.stg_genres_movies gm ON gm.movie_id = m.movie_id
LEFT JOIN silver.stg_genres g ON g.genre_id = gm.genre_id
GROUP BY m.movie_id, m.title, m.release_year
ORDER BY m.movie_id;

INSERT INTO gold.dim_date (date_id, rated_at, day, month, year, day_of_week, day_name, week, month_name, quarter)
SELECT 
    TO_CHAR(d, 'YYYYMMDD')::INT AS date_id,
    d AS rated_at,
    EXTRACT(DAY FROM d)::INT AS day,
    EXTRACT(MONTH FROM d)::INT AS month,
    EXTRACT(YEAR FROM d)::INT AS year,
    EXTRACT(ISODOW FROM d)::INT AS day_of_week,
    TRIM(TO_CHAR(d, 'Day')) AS day_name,
    EXTRACT(WEEK FROM d)::INT AS week,
    TRIM(TO_CHAR(d, 'Month')) AS month_name,
    EXTRACT(QUARTER FROM d)::INT AS quarter
FROM GENERATE_SERIES(
    (SELECT MIN(rated_at)::DATE FROM silver.stg_ratings),
    (SELECT MAX(rated_at)::DATE FROM silver.stg_ratings),
    INTERVAL '1 day'
) AS gs(d);

INSERT INTO gold.dim_time (time_id, rated_time, second, minute, hour, time_of_day)
SELECT 
    TO_CHAR(MAKE_INTERVAL(secs => sec), 'HH24MISS')::INT AS time_id,
    MAKE_TIME(sec / 3600, (sec / 60) % 60, sec % 60) AS rated_time,
    sec % 60 AS second,
    (sec / 60) % 60 AS minute,
    sec / 3600 AS hour,
    CASE 
        WHEN sec / 3600 BETWEEN 5 AND 11 THEN 'morning'
        WHEN sec / 3600 BETWEEN 12 AND 17 THEN 'afternoon'
        WHEN sec / 3600 BETWEEN 18 AND 21 THEN 'evening'
        ELSE 'night'
    END AS time_of_day
FROM GENERATE_SERIES(0, 86399) AS gs(sec);

INSERT INTO gold.fact_rating (rating_id, rating, rating_count, rating_percentage, user_id, time_id, date_id, movie_id)
SELECT 
    r.rating_id,
    r.rating,
    1 AS rating_count,
    ROUND((r.rating / 5.0) * 100)::INT AS rating_percentage,
    r.user_id,
    TO_CHAR(r.rated_at, 'HH24MISS')::INT AS time_id,
    TO_CHAR(r.rated_at, 'YYYYMMDD')::INT AS date_id,
    r.movie_id
FROM silver.stg_ratings r
ORDER BY r.rating_id;

COMMIT;