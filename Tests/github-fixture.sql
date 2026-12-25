-- For a disposable test database only. Every new organization gets a connected GitHub
-- account that shares studio/app, as if an owner had approved it in the browser.
INSERT INTO github_installations VALUES (70, 'studio', true, false, now());
INSERT INTO github_installation_repositories VALUES (70, 7, 'studio/app', true);
CREATE FUNCTION connect_test_github() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    INSERT INTO org_github_installations (org_id, installation_id) VALUES (NEW.id, 70);
    RETURN NEW;
END $$;
CREATE TRIGGER connect_test_github AFTER INSERT ON organizations FOR EACH ROW EXECUTE FUNCTION connect_test_github();
