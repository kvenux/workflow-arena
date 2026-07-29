import pytest
from sqlalchemy import Column, Integer

from sqlmodel import Field, SQLModel


@pytest.mark.parametrize(
    ("keyword", "value"),
    [
        ("primary_key", False),
        ("nullable", None),
        ("foreign_key", None),
        ("unique", False),
        ("index", False),
    ],
)
def test_explicit_column_options_conflict_with_sa_column(keyword, value):
    with pytest.raises(RuntimeError, match=keyword):
        Field(sa_column=Column(Integer), **{keyword: value})


def test_existing_column_extension_conflicts_remain_enforced():
    with pytest.raises(RuntimeError, match="sa_column_args"):
        Field(sa_column=Column(Integer), sa_column_args=("ignored",))
    with pytest.raises(RuntimeError, match="sa_column_kwargs"):
        Field(sa_column=Column(Integer), sa_column_kwargs={"index": True})


def test_standalone_sa_column_is_preserved():
    supplied = Column(Integer, primary_key=True, unique=True)

    class Item(SQLModel, table=True):
        id: int = Field(sa_column=supplied)

    assert Item.__table__.c.id is supplied
    assert Item.__table__.c.id.primary_key
    assert Item.__table__.c.id.unique


def test_generated_column_defaults_and_explicit_options_still_work():
    class Record(SQLModel, table=True):
        id: int = Field(primary_key=True)
        code: str = Field(index=True, unique=True, nullable=False)

    assert Record.__table__.c.id.primary_key
    assert Record.__table__.c.code.index
    assert Record.__table__.c.code.unique
    assert not Record.__table__.c.code.nullable
